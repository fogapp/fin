# typed: strict

module MarketData
  # Batched per-security chart stats for list payloads: a ~30-point close
  # sparkline, the latest price with its date, and the day-over-day change —
  # computed from EOD closes in two queries total (never per-row), then
  # overlaid with the spot quote where one is at least as fresh as the newest
  # close (equities intraday, crypto round the clock).
  #
  # The change is the move into the *latest* price, so it is only reported
  # while that price is current: a close from two weeks ago still has a
  # day-over-day change, but showing it as today's is a lie.
  class DailyStats
    extend T::Sig

    SPARK_DAYS = 45 # calendar window that comfortably covers 30 trading days
    SPARK_POINTS = 30
    # Sessions a price may have missed and still be "the latest" (a weekend
    # or a holiday in front of today's close).
    CURRENT_WITHIN_SESSIONS = 1

    Stat = Struct.new(:spark, :day_change_pct, :last_close, :last_date, :source, :as_of, keyword_init: true)

    sig { params(security_ids: T::Array[String]).returns(T::Hash[String, Stat]) }
    def self.call(security_ids)
      return {} if security_ids.empty?

      since  = Date.current - SPARK_DAYS
      closes = PriceSeries.daily_closes_by_security(security_ids.to_h { |sid| [ sid, since ] })
                          .transform_values { |by_date| by_date.sort.map { |date, close| [ date, close.to_f ] } }
      quotes = InstrumentQuote.where(security_id: security_ids).index_by(&:security_id)

      (closes.keys | quotes.keys).each_with_object({}) do |sid, stats|
        rows  = closes[sid] || []
        quote = quotes[sid]
        newest = rows.last
        quote = nil if quote && newest && quote.as_of.to_date < newest.first

        stats[sid] = quote ? from_quote(rows, quote) : from_closes(rows)
      end
    end

    sig { params(rows: T::Array[[ Date, Float ]]).returns(Stat) }
    def self.from_closes(rows)
      recent = rows.last(SPARK_POINTS)
      last   = recent.last
      prev   = recent[-2]
      change = ((last.last - prev.last) / prev.last * 100).round(2) if last && prev && prev.last.positive? && current?(last.first)

      Stat.new(spark: recent.map(&:last), day_change_pct: change, last_close: last&.last,
               last_date: last&.first, source: "eod", as_of: last&.first&.end_of_day)
    end
    private_class_method :from_closes

    # The quote stands in for (or after) the newest close: it becomes the
    # sparkline's last point, and its change is the provider's own figure
    # when it gave one, else the move from the last close before its day.
    sig { params(rows: T::Array[[ Date, Float ]], quote: InstrumentQuote).returns(Stat) }
    def self.from_quote(rows, quote)
      date   = quote.as_of.to_date
      price  = quote.price.to_f
      before = rows.reject { |row_date, _| row_date >= date }
      prev   = before.last
      change = if !current?(date)
        nil
      elsif quote.change_pct_24h
        quote.change_pct_24h.to_f.round(2)
      elsif prev && prev.last.positive?
        ((price - prev.last) / prev.last * 100).round(2)
      end

      Stat.new(spark: (before.map(&:last) + [ price ]).last(SPARK_POINTS), day_change_pct: change,
               last_close: price, last_date: date, source: quote.source, as_of: quote.as_of)
    end
    private_class_method :from_quote

    sig { params(date: Date).returns(T::Boolean) }
    def self.current?(date)
      Calendar.sessions_since(date) <= CURRENT_WITHIN_SESSIONS
    end
    private_class_method :current?
  end
end
