# typed: strict

module MarketData
  module Providers
    # Tiingo serves candles for two instrument shapes: equities/ETFs/mutual
    # funds get the split- and dividend-adjusted daily series (with corporate
    # actions extracted, mirroring the Alpha Vantage provider), and crypto
    # gets full OHLCV from the crypto endpoint — richer than keyless
    # CoinGecko, which is close-only and capped at a trailing year.
    class Tiingo
      extend T::Sig

      # Candle/action source column is an open string vocabulary at the DB
      # boundary — derive it from the enum so the two can never drift.
      SOURCE = T.let(Provider::Tiingo.serialize, String)

      # Tiingo's daily endpoint returns the whole listing history when no
      # startDate is given; compact syncs only need the recent window.
      COMPACT_WINDOW = T.let(45, Integer)

      # Tiingo crypto tickers are <base><quote> pairs; we always price in USD.
      sig { params(security: Security).returns(String) }
      def self.crypto_pair(security)
        "#{T.must(security.ticker).downcase}usd"
      end

      sig { void }
      def initialize
        @client = T.let(::Tiingo::Client.new, ::Tiingo::Client)
      end

      # Fetches candles and upserts candles (+ corporate_actions for
      # non-crypto). Returns the number of candle rows written. `since` is the
      # newest provider candle already stored: the top-up window reaches back
      # to it, so an instrument that went unsynced for months has no hole.
      sig do
        params(security: Security, link: InstrumentDataLink, full: T::Boolean, since: T.nilable(Date))
          .returns(Integer)
      end
      def sync_candles(security, link, full: false, since: nil)
        start = full ? nil : window_start(since)
        now = Time.current

        if crypto?(security)
          pair = link.provider_ref.presence || resolve_pair!(security, link)
          CandleWriter.write!(security, @client.crypto_prices(pair, start_date: start),
                              source: SOURCE, adjusted: false, now: now)
        else
          rows = @client.daily_prices(T.must(security.ticker), start_date: start)
          CandleWriter.write_corporate_actions!(security, rows, source: SOURCE, now: now)
          CandleWriter.write!(security, rows, source: SOURCE, now: now)
        end
      end

      # Tiingo answers many crypto pairs in one request, so topping up every
      # held token costs one request per BATCH_SIZE instead of one each. Each
      # answered instrument gets its candles and — from the newest row, the
      # day still in progress — a spot quote with its change on the prior
      # close. Returns the securities Tiingo answered for; the rest it does
      # not price. Tiingo refuses a crypto request naming more than 5 tickers
      # (HTTP 400 "A limit of 5 tickers may be requested at a time").
      BATCH_SIZE = 5
      BATCH_WINDOW_DAYS = 7

      sig do
        params(pairs: T::Hash[Security, InstrumentDataLink], since: T::Hash[String, T.nilable(Date)])
          .returns(T::Array[Security])
      end
      def sync_crypto_batch(pairs, since: {})
        answered = []
        now = Time.current

        pairs.each_slice(BATCH_SIZE) do |slice|
          by_pair = slice.to_h { |security, link| [ link.provider_ref.presence || resolve_pair!(security, link), security ] }
          oldest = slice.map { |security, _| since[security.id] }.compact.min
          start = [ oldest, Date.current - BATCH_WINDOW_DAYS ].compact.min - 1

          @client.crypto_prices_batch(by_pair.keys, start_date: start).each do |pair, rows|
            security = by_pair[pair]
            next if security.nil? || rows.empty?

            CandleWriter.write!(security, rows, source: SOURCE, adjusted: false, now: now)
            write_quote!(security, rows, now: now)
            answered << security
          end
        end

        answered
      end

      # Spot quotes for exchange-traded instruments from the IEX feed, one
      # request per QUOTE_BATCH tickers. Returns how many quotes were written.
      QUOTE_BATCH = 100

      sig { params(securities: T::Array[Security]).returns(Integer) }
      def sync_quotes(securities)
        written = 0
        now = Time.current

        securities.each_slice(QUOTE_BATCH) do |slice|
          by_ticker = slice.group_by { |security| ::Tiingo::Client.ticker(::Tiingo::Client.symbol(T.must(security.ticker))) }
          quotes = @client.iex_quotes(by_ticker.keys)
          # An answer far larger than the question means the ticker filter was
          # ignored and the whole feed came back; that is megabytes a poll.
          raise ::Tiingo::Error, "Tiingo IEX returned #{quotes.size} quotes for #{by_ticker.size} tickers" if quotes.size > by_ticker.size * 2

          rows = quotes.flat_map do |quote|
            Array(by_ticker[quote[:ticker]]).map do |security|
              prev = quote[:prev_close]
              change = prev&.positive? ? ((quote[:price] - prev) / prev * 100).round(4) : nil
              { security_id: security.id, price: quote[:price], currency: "USD", source: SOURCE,
                change_pct_24h: change, as_of: quote[:as_of] || now, created_at: now, updated_at: now }
            end
          end
          next if rows.empty?

          InstrumentQuote.upsert_all(rows, unique_by: :security_id,
                                           update_only: %i[price currency source change_pct_24h as_of])
          written += rows.size
        end

        written
      end

      # Raw closes since `from`, without storing anything — for comparing
      # against another source.
      sig { params(security: Security, from: Date).returns(T::Hash[Date, BigDecimal]) }
      def fetch_closes(security, from:)
        rows = if crypto?(security)
          @client.crypto_prices(self.class.crypto_pair(security), start_date: from)
        else
          @client.daily_prices(T.must(security.ticker), start_date: from)
        end
        rows.to_h { |row| [ row[:date], row[:close].to_d ] }
      end

      private

      sig { params(security: Security).returns(T::Boolean) }
      def crypto?(security)
        security.instrument_class == Instruments::InstrumentClass::Crypto
      end

      # Where a top-up starts: far enough back to overlap what is stored.
      sig { params(since: T.nilable(Date)).returns(Date) }
      def window_start(since)
        compact = COMPACT_WINDOW.days.ago.to_date
        since ? [ since - 5, compact ].min : compact
      end

      # The newest daily row is the day in progress: its close is the latest
      # trade, and the row before it is the prior close.
      sig { params(security: Security, rows: T::Array[T::Hash[Symbol, T.untyped]], now: ActiveSupport::TimeWithZone).void }
      def write_quote!(security, rows, now:)
        sorted = rows.select { |row| row[:close] }.sort_by { |row| row[:date] }
        last = sorted.last
        return if last.nil? || last[:date] < Date.current - 1

        prev = sorted[-2]&.fetch(:close)
        change = prev&.positive? ? ((last[:close] - prev) / prev * 100).round(4) : nil
        InstrumentQuote.upsert(
          { security_id: security.id, price: last[:close], currency: "USD", source: SOURCE,
            change_pct_24h: change, as_of: now, created_at: now, updated_at: now },
          unique_by: :security_id, update_only: %i[price currency source change_pct_24h as_of]
        )
      end

      sig { params(security: Security, link: InstrumentDataLink).returns(String) }
      def resolve_pair!(security, link)
        pair = self.class.crypto_pair(security)
        link.update!(provider_ref: pair)
        pair
      end
    end
  end
end
