# typed: strict

module MarketData
  module Providers
    # Equities/ETFs/mutual funds: split- and dividend-adjusted daily candles,
    # with corporate actions extracted from the adjusted series.
    class AlphaVantage
      extend T::Sig

      sig { void }
      def initialize
        @client = T.let(::AlphaVantage::Client.new, T.untyped)
      end

      # Candle/action source column is an open string vocabulary at the DB
      # boundary — derive it from the enum so the two can never drift.
      SOURCE = T.let(Provider::AlphaVantage.serialize, String)

      # Compact is the trailing ~100 sessions; a gap longer than that needs
      # the full series to close.
      COMPACT_SESSIONS_DAYS = 130

      # Fetches candles and upserts candles + corporate_actions. Returns the
      # number of candle rows written. `since` is the newest provider candle
      # already stored.
      sig do
        params(security: Security, link: InstrumentDataLink, full: T::Boolean, since: T.nilable(Date))
          .returns(Integer)
      end
      def sync_candles(security, link, full: false, since: nil)
        full ||= !since.nil? && since < Date.current - COMPACT_SESSIONS_DAYS
        outputsize = full ? "full" : "compact"
        now = Time.current

        begin
          rows = @client.daily_time_series_adjusted(T.must(security.ticker), outputsize: outputsize)
        rescue ::AlphaVantage::PremiumEndpointError
          # The adjusted series is a paid endpoint; a free key still gets raw
          # daily closes (no split/dividend adjustment, compact window only).
          rows = @client.daily_time_series(T.must(security.ticker), outputsize: "compact")
          return CandleWriter.write!(security, rows, source: SOURCE, adjusted: false, now: now)
        end
        return 0 if rows.empty?

        CandleWriter.write_corporate_actions!(security, rows, source: SOURCE, now: now)
        CandleWriter.write!(security, rows, source: SOURCE, now: now)
      end

      # Raw closes since `from`, without storing anything — for comparing
      # against another source. Raw daily compact (~100 sessions) is free-tier
      # friendly; adjusted daily is not.
      sig { params(security: Security, from: Date).returns(T::Hash[Date, BigDecimal]) }
      def fetch_closes(security, from:)
        @client.daily_time_series(T.must(security.ticker), outputsize: "compact")
               .select { |row| row[:date] >= from }
               .to_h { |row| [ row[:date], row[:close].to_d ] }
      end
    end
  end
end
