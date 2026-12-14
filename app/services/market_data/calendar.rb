# typed: strict

module MarketData
  # When prices are worth fetching. US-market clock, no holiday table: a
  # holiday costs each instrument one empty request at the evening refresh
  # point and one at the next morning's, then nothing until the next session.
  #
  # Two ideas live here:
  #
  # - refresh points — the moments new end-of-day data is expected. An
  #   instrument synced since the latest point has nothing new to ask for, so
  #   the sync job can run every hour and only spend requests on what is due.
  # - the quote window — the stretch of a trading day in which spot quotes
  #   move, plus a little after the close so the last poll carries it.
  module Calendar
    extend T::Sig

    ZONE = T.let(ActiveSupport::TimeZone["America/New_York"], ActiveSupport::TimeZone)

    # End-of-day data is published after the close; mutual-fund NAVs and late
    # corrections land overnight, so the morning point picks those up.
    EVENING_POINT = T.let([ 17, 30 ].freeze, T::Array[Integer])
    MORNING_POINT = T.let([ 6, 0 ].freeze, T::Array[Integer])

    MARKET_OPEN  = T.let([ 9, 30 ].freeze, T::Array[Integer])
    MARKET_CLOSE = T.let([ 16, 0 ].freeze, T::Array[Integer])
    # Polls keep going this long after the close so one lands on the final print.
    QUOTE_GRACE = T.let(20.minutes, ActiveSupport::Duration)

    # The most recent moment fresh daily data became worth asking for.
    # Exchange-traded instruments get an evening point on trading days and a
    # morning point the day after one; crypto trades every day, so it gets
    # both points daily.
    sig { params(now: T.any(Time, ActiveSupport::TimeWithZone), crypto: T::Boolean).returns(ActiveSupport::TimeWithZone) }
    def self.last_refresh_point(now = Time.current, crypto: false)
      local = now.in_time_zone(ZONE)
      points = (0..4).flat_map do |days_back|
        date = local.to_date - days_back
        [ (at(date, EVENING_POINT) if crypto || weekday?(date)),
          (at(date, MORNING_POINT) if crypto || weekday?(date - 1)) ]
      end
      T.must(points.compact.select { |point| point <= local }.max)
    end

    # The trading day whose close a sync at `now` should already hold: the
    # latest weekday whose evening refresh point has passed.
    sig { params(now: T.any(Time, ActiveSupport::TimeWithZone)).returns(Date) }
    def self.expected_session_date(now = Time.current)
      local = now.in_time_zone(ZONE)
      date = local.to_date
      date -= 1 until weekday?(date) && at(date, EVENING_POINT) <= local
      date
    end

    sig { params(now: T.any(Time, ActiveSupport::TimeWithZone)).returns(T::Boolean) }
    def self.quote_window?(now = Time.current)
      local = now.in_time_zone(ZONE)
      return false unless weekday?(local.to_date)

      local >= at(local.to_date, MARKET_OPEN) && local <= at(local.to_date, MARKET_CLOSE) + QUOTE_GRACE
    end

    sig { params(date: Date).returns(T::Boolean) }
    def self.weekday?(date)
      !date.saturday? && !date.sunday?
    end

    # Weekdays strictly after `date` up to and including `today` — how many
    # sessions a price dated `date` has missed.
    sig { params(date: Date, today: Date).returns(Integer) }
    def self.sessions_since(date, today = Date.current)
      return 0 if date >= today

      ((date + 1)..today).count { |day| weekday?(day) }
    end

    sig { params(date: Date, hour_minute: T::Array[Integer]).returns(ActiveSupport::TimeWithZone) }
    def self.at(date, hour_minute)
      ZONE.local(date.year, date.month, date.day, hour_minute.fetch(0), hour_minute.fetch(1))
    end
    private_class_method :at
  end
end
