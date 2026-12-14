# typed: strict

module MarketData
  # Spot prices between end-of-day candles, batched so that a poll costs a
  # request or two however many instruments are tracked:
  #
  # - Exchange-traded instruments (equities, ETFs) from Tiingo's IEX feed,
  #   while the market is open and once just after the close. Mutual funds
  #   have no intraday price and are left to their daily NAV.
  # - Crypto pinned to Tiingo from its multi-pair price endpoint, round the
  #   clock. The same answer carries the daily candles, so held tokens stay
  #   current without the candle sync spending a request on each.
  #
  # Quotes land in instrument_quotes, which every price read prefers while it
  # is at least as fresh as the newest candle (PriceSeries.latest_quote).
  module QuoteSync
    extend T::Sig

    QUOTED_CLASSES = T.let([ Instruments::InstrumentClass::Equity, Instruments::InstrumentClass::Etf ].freeze,
                           T::Array[Instruments::InstrumentClass])
    # Held instruments beyond this many go unquoted intraday; their daily
    # candle still arrives. Keeps a poll to a handful of requests.
    MAX_QUOTED = 300

    # Set when the IEX feed answers in a way we can't use (see
    # Providers::Tiingo#sync_quotes); polling stops for a day rather than
    # repeating the mistake every fifteen minutes.
    IEX_UNUSABLE_KEY = "market_data:tiingo_iex_unusable"

    Result = Struct.new(:equities, :crypto, :skipped, keyword_init: true)

    sig { params(now: T.any(Time, ActiveSupport::TimeWithZone), crypto: T::Boolean).returns(Result) }
    def self.run(now: Time.current, crypto: true)
      result = Result.new(equities: 0, crypto: 0, skipped: nil)
      unless ::Tiingo.configured?
        result.skipped = "tiingo not configured"
        return result
      end
      if Quota.blocked?(Provider::Tiingo, now: now)
        result.skipped = "tiingo rate limited"
        return result
      end

      begin
        Current.set(household: nil) do
          tracked = Universe.new.tracked
          result.equities = sync_equities(tracked) if Calendar.quote_window?(now)
          result.crypto   = sync_crypto(tracked) if crypto
        end
      rescue ::Tiingo::RateLimitError => e
        result.skipped = e.message
      end
      result
    end

    sig { params(tracked: T::Array[Security]).returns(Integer) }
    def self.sync_equities(tracked)
      return 0 if Rails.cache.read(IEX_UNUSABLE_KEY)

      quoted = tracked.select { |security| QUOTED_CLASSES.include?(security.instrument_class) }.first(MAX_QUOTED)
      return 0 if quoted.empty?

      Providers::Tiingo.new.sync_quotes(quoted)
    rescue ::Tiingo::RateLimitError
      raise
    rescue ::Tiingo::Error => e
      Rails.cache.write(IEX_UNUSABLE_KEY, true, expires_in: 1.day)
      Rails.logger.error("[MarketData::QuoteSync] equity quotes paused for a day: #{e.message}")
      0
    end
    private_class_method :sync_equities

    # Only instruments already pinned to Tiingo with history: a first-time
    # backfill is the candle sync's job, and a disabled link is one Tiingo
    # doesn't price.
    sig { params(tracked: T::Array[Security]).returns(Integer) }
    def self.sync_crypto(tracked)
      crypto = tracked.select { |security| security.instrument_class == Instruments::InstrumentClass::Crypto }
      return 0 if crypto.empty?

      links = InstrumentDataLink.enabled
                                .where(security_id: crypto.map(&:id), capability: Capability::Candles,
                                       provider: Provider::Tiingo)
                                .index_by(&:security_id)
      latest = PriceSeries.latest_provider_candle_dates(links.keys)
      batch = crypto.filter_map do |security|
        link = links[security.id]
        [ security, link ] if link && latest.key?(security.id) && !link.in_backoff?
      end
      return 0 if batch.empty?

      answered = Providers::Tiingo.new.sync_crypto_batch(batch.to_h, since: latest)
      Scheduler.settle_batch!(batch, answered)
      answered.size
    end
    private_class_method :sync_crypto
  end
end
