# typed: strict

module MarketData
  # The single read API for prices: adjusted daily closes for charts and
  # valuation, and the freshest available spot with explicit staleness.
  module PriceSeries
    extend T::Sig

    Spot = Struct.new(:price, :currency, :as_of, :source, keyword_init: true) do
      extend T::Sig

      sig { returns(T.nilable(Integer)) }
      def age_days
        return nil if as_of.nil?

        ((Time.current - as_of.to_time) / 1.day).floor
      end
    end

    # [[date, adjusted_close_decimal], ...] ascending. Candles win per date;
    # legacy market_prices fill the dates candles don't cover yet, so one
    # fresh candle can never erase an instrument's price history while the
    # candle store backfills.
    sig { params(security: Security, from: T.nilable(Date), to: Date).returns(T::Array[[ Date, BigDecimal ]]) }
    def self.daily_closes(security, from: nil, to: Date.current)
      candles = Candle.daily.where(security_id: security.id).where(date: ..to)
      legacy  = MarketPrice.where(security_id: security.id).where(date: ..to)
      if from
        candles = candles.where(date: from..)
        legacy  = legacy.where(date: from..)
      end

      merged = legacy.pluck(:date, Arel.sql("COALESCE(adjusted_close, close)")).to_h
      merged.merge!(candles.pluck(:date, Arel.sql("COALESCE(adjusted_close, close)")).to_h)
      merged.sort.map { |d, c| [ d, c.to_d ] }
    end

    # daily_closes for many instruments in two queries instead of two per
    # instrument. Same candles-over-legacy precedence, same COALESCE. Returns
    # {security_id => {date => adjusted_close}}; instruments with no prices in
    # their window are simply absent.
    #
    # `windows` is {security_id => earliest date that instrument needs}. Each
    # instrument keeps its OWN lower bound, carried into SQL as a joined VALUES
    # list. Collapsing them to one global minimum instead — the obvious way to
    # write this — measured four times SLOWER than the per-instrument queries
    # it replaced on the production portfolio: one holding first bought years
    # ago drags every other instrument's window back with it, and the two
    # scans then haul most of a 2M-row market_prices and a 1.4M-row candles
    # table into Ruby to discard nearly all of it. Two queries only beat
    # several hundred when they don't also read far more rows.
    sig do
      params(windows: T::Hash[String, Date], to: Date)
        .returns(T::Hash[String, T::Hash[Date, BigDecimal]])
    end
    def self.daily_closes_by_security(windows, to: Date.current)
      bounds = windows.compact
      return {} if bounds.empty?

      values = bounds.map { |security_id, from|
        ::ActiveRecord::Base.sanitize_sql_array([ "(?::uuid, ?::date)", security_id, from ])
      }.join(", ")

      out = T.let(Hash.new { |h, k| h[k] = {} }, T::Hash[String, T::Hash[Date, BigDecimal]])
      # Legacy first so candles overwrite it on shared dates.
      [
        [ "market_prices", "" ],
        [ "candles", "AND p.granularity = '1d'" ]
      ].each do |table, extra|
        sql = ::ActiveRecord::Base.sanitize_sql_array([ <<~SQL.squish, to ])
          SELECT p.security_id, p.date, COALESCE(p.adjusted_close, p.close)
          FROM #{table} p
          JOIN (VALUES #{values}) AS w(security_id, from_date)
            ON w.security_id = p.security_id
          WHERE p.date >= w.from_date AND p.date <= ? #{extra}
        SQL

        ::ActiveRecord::Base.connection.select_rows(sql).each do |security_id, date, close|
          T.must(out[security_id])[date.to_date] = close.to_d
        end
      end
      out
    end

    # The newest close strictly before each instrument's own date, in one
    # query per table (candles win a shared date, as above).
    # Seeds a daily_closes_by_security window so "the last close on or before
    # day d" is answerable for every d in it, however far back that close is.
    # Returns {security_id => [date, adjusted_close]}.
    #
    # A LATERAL probe per instrument, as in edge_closes_by_security: it walks
    # the (security_id, date) index back from the bound and stops at the first
    # row. The DISTINCT ON this replaced sorted every earlier row of every
    # instrument to keep one — 1.0–2.0 s of each cold portfolio series in
    # production.
    sig { params(befores: T::Hash[String, Date]).returns(T::Hash[String, [ Date, BigDecimal ]]) }
    def self.closes_before_by_security(befores)
      bounds = befores.compact
      return {} if bounds.empty?

      values = bounds.map { |security_id, before|
        ::ActiveRecord::Base.sanitize_sql_array([ "(?::uuid, ?::date)", security_id, before ])
      }.join(", ")

      picks = [
        [ "market_prices", "" ],
        [ "candles", "AND p.granularity = '1d'" ]
      ].map do |table, extra|
        sql = <<~SQL.squish
          SELECT w.security_id, edge.date, edge.close
          FROM (VALUES #{values}) AS w(security_id, before_date)
          JOIN LATERAL (
            SELECT p.date, COALESCE(p.adjusted_close, p.close) AS close
            FROM #{table} p
            WHERE p.security_id = w.security_id AND p.date < w.before_date #{extra}
            ORDER BY p.date DESC
            LIMIT 1
          ) edge ON TRUE
        SQL
        ::ActiveRecord::Base.connection.select_rows(sql).to_h { |id, date, close| [ id, [ date.to_date, close.to_d ] ] }
      end
      legacy, candles = picks

      legacy.merge(candles) { |_id, legacy_pick, candle_pick| legacy_pick.first > candle_pick.first ? legacy_pick : candle_pick }
    end

    # One close per instrument: the newest close, or with on_or_after: the
    # first close on or after that date (a year-to-date baseline). Same
    # candles-over-legacy precedence on a shared date.
    # Returns {security_id => [date, adjusted_close]}.
    #
    # Each table is read through a LATERAL probe per instrument, which walks
    # one end of the (security_id, date) index and stops at the first row.
    # The DISTINCT ON this replaced sorted every stored row of every
    # instrument to keep one — 1.4 s of the market list's 2.5 s in production.
    sig do
      params(security_ids: T::Array[String], on_or_after: T.nilable(Date))
        .returns(T::Hash[String, [ Date, BigDecimal ]])
    end
    def self.edge_closes_by_security(security_ids, on_or_after: nil)
      return {} if security_ids.empty?

      direction = on_or_after ? "ASC" : "DESC"
      bound = on_or_after ? ::ActiveRecord::Base.sanitize_sql_array([ "AND p.date >= ?", on_or_after ]) : ""
      picks = [
        [ "market_prices", "" ],
        [ "candles", "AND p.granularity = '1d'" ]
      ].map do |table, extra|
        sql = <<~SQL.squish
          SELECT ids.security_id, edge.date, edge.close
          FROM (VALUES #{uuid_values(security_ids)}) AS ids(security_id)
          JOIN LATERAL (
            SELECT p.date, COALESCE(p.adjusted_close, p.close) AS close
            FROM #{table} p
            WHERE p.security_id = ids.security_id #{extra} #{bound}
            ORDER BY p.date #{direction}
            LIMIT 1
          ) edge ON TRUE
        SQL
        ::ActiveRecord::Base.connection.select_rows(sql).to_h { |id, date, close| [ id, [ date.to_date, close.to_d ] ] }
      end
      legacy, candles = picks

      legacy.merge(candles) do |_id, legacy_pick, candle_pick|
        better = on_or_after ? legacy_pick.first < candle_pick.first : legacy_pick.first > candle_pick.first
        better ? legacy_pick : candle_pick
      end
    end

    # The newest daily candle a *provider* wrote per instrument (custodian
    # closes aren't provider history). What the candle sync reads to decide
    # whether an instrument is due, needs a full backfill, and where a top-up
    # should start. Instruments with none are absent.
    sig { params(security_ids: T::Array[String]).returns(T::Hash[String, Date]) }
    def self.latest_provider_candle_dates(security_ids)
      return {} if security_ids.empty?

      sql = ::ActiveRecord::Base.sanitize_sql_array([ <<~SQL.squish, CustodianPrices::SOURCE ])
        SELECT ids.security_id, edge.date
        FROM (VALUES #{uuid_values(security_ids)}) AS ids(security_id)
        JOIN LATERAL (
          SELECT p.date FROM candles p
          WHERE p.security_id = ids.security_id AND p.granularity = '1d' AND p.source <> ?
          ORDER BY p.date DESC
          LIMIT 1
        ) edge ON TRUE
      SQL
      ::ActiveRecord::Base.connection.select_rows(sql).to_h { |id, date| [ id, date.to_date ] }
    end

    sig { params(security_ids: T::Array[String]).returns(String) }
    def self.uuid_values(security_ids)
      security_ids.uniq.map { |id| ::ActiveRecord::Base.sanitize_sql_array([ "(?::uuid)", id ]) }.join(", ")
    end
    private_class_method :uuid_values

    # Close on `date`, falling back to the most recent close within
    # `max_staleness_days` before it (weekends/gaps). Same candles-over-legacy
    # precedence as daily_closes. Nil when nothing is close enough.
    sig { params(security: Security, date: Date, max_staleness_days: Integer).returns(T.nilable(BigDecimal)) }
    def self.close_on(security, date, max_staleness_days: 7)
      from = date - max_staleness_days
      daily_closes(security, from: from, to: date).last&.last
    end

    # Freshest price with provenance and staleness: whichever is newer of the
    # spot quote and the newest daily candle, then legacy market_prices. A
    # quote only wins while it is at least as recent as the candle — a quote
    # feed that stops (a removed key, a ticker the feed dropped) must not
    # shadow the closes that keep arriving.
    sig { params(security: Security).returns(T.nilable(Spot)) }
    def self.latest_quote(security)
      quote  = InstrumentQuote.find_by(security_id: security.id)
      candle = Candle.daily.where(security_id: security.id).order(date: :desc).first

      if quote && (candle.nil? || quote.as_of.to_date >= candle.date)
        return Spot.new(price: quote.price.to_d, currency: quote.currency,
                        as_of: quote.as_of, source: quote.source)
      end

      if candle
        return Spot.new(price: (candle.adjusted_close || candle.close).to_d,
                        currency: candle.currency, as_of: candle.date.to_time,
                        source: candle.source)
      end

      legacy = MarketPrice.where(security_id: security.id).order(date: :desc).first
      return nil unless legacy

      Spot.new(price: legacy.close.to_d, currency: "USD",
               as_of: legacy.date.to_time, source: "legacy")
    end
  end
end
