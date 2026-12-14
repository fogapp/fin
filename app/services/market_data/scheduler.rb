# typed: strict

module MarketData
  # The candle sync. Runs every hour and is safe to run any number of times:
  # each run works out which instruments are *due* — nothing fetched since the
  # last moment new end-of-day data was expected (MarketData::Calendar) — and
  # spends provider requests only on those, in MarketData::Universe's
  # priority order. A run that finds nothing due costs no requests, so a
  # second trigger (a workflow, another household's schedule, a manual run)
  # is free rather than a second bite out of the hourly allowance.
  #
  # What one run can't finish, the next hour's continues: instruments synced
  # this wave are no longer due, so the walk resumes where the budget ran
  # out. Budgets are the smaller of a per-run cap and what the shared
  # MarketData::Quota ledger says is left after a reserve for interactive
  # calls (search, a manual refresh, quote polling).
  #
  # Tiingo answers many crypto pairs per request, so crypto top-ups go out in
  # batches before the per-instrument walk.
  #
  # Per-link exponential backoff keeps failing instruments from starving
  # healthy ones; a provider that keeps saying "no such symbol" gets the link
  # disabled (InstrumentDataLink::DISABLE_AFTER).
  class Scheduler
    extend T::Sig

    # Per-run ceilings. The quota ledger usually binds first.
    DEFAULT_BUDGETS = T.let({
      Provider::Tiingo => 40,
      Provider::AlphaVantage => 20,
      Provider::CoinGecko => 20,
      Provider::CoinMarketCap => 0 # quote-batch pipeline, not per-instrument candles
    }.freeze, T::Hash[Provider, Integer])

    # Requests left alone for interactive use each window.
    RESERVE = T.let({
      Provider::Tiingo => 12,
      Provider::AlphaVantage => 10
    }.freeze, T::Hash[Provider, Integer])

    Result = Struct.new(:synced, :failed, :fresh, :backoff, :deferred, :disabled, keyword_init: true) do
      extend T::Sig

      # Due but not attempted this run: in backoff, or deferred to a later
      # hour because the provider's allowance ran out.
      sig { returns(Integer) }
      def skipped
        backoff + deferred
      end

      sig { returns(T::Boolean) }
      def attempted?
        (synced + failed + deferred).positive?
      end
    end

    sig { params(budgets: T::Hash[Provider, Integer], pace: T::Boolean, now: T.any(Time, ActiveSupport::TimeWithZone)).void }
    def initialize(budgets: DEFAULT_BUDGETS, pace: true, now: Time.current)
      @budgets = T.let(
        budgets.to_h { |provider, cap| [ provider, [ cap, Quota.available(provider, reserve: RESERVE[provider].to_i) ].min ] },
        T::Hash[Provider, Integer]
      )
      @pace = pace
      @now  = now
    end

    # One instrument through its pinned provider: a full history the first
    # time, a top-up reaching back to the newest stored candle after.
    # Records link health and stamps last_synced_at on success; errors
    # propagate for the caller's policy (the hourly run backs the link off, an
    # on-demand job retries). A provider that answers with no rows at all
    # raises NoDataError — it doesn't price this instrument.
    sig { params(security: Security, link: InstrumentDataLink, since: T.untyped).returns(Integer) }
    def self.sync_candles!(security, link, since: :lookup)
      provider = Router.provider_instance(T.unsafe(link).provider)
      since = PriceSeries.latest_provider_candle_dates([ security.id ])[security.id] if since == :lookup
      # Custodian closes (CustodianPrices) aren't provider history: an
      # instrument priced only by its custodian still needs a full backfill.
      written = provider.sync_candles(security, link, full: since.nil?, since: since)
      raise NoDataError, "#{T.unsafe(link).provider.serialize} returned no prices for #{security.ticker}" if written.zero?

      link.record_success!
      security.update_column(:last_synced_at, Time.current)
      written
    end

    # Matched by name so referencing a provider's error class never forces a
    # Zeitwerk load (the classes live inside each provider's client file).
    RATE_LIMIT_ERRORS = T.let(%w[
      AlphaVantage::RateLimitError
      CoinGecko::Client::RateLimitError
      CoinMarketCap::RateLimitError
      Tiingo::RateLimitError
    ].freeze, T::Array[String])

    # The provider doesn't carry the instrument; asking again won't help.
    PERMANENT_ERRORS = T.let(%w[
      AlphaVantage::NotFoundError
      MarketData::NoDataError
      Tiingo::NotFoundError
    ].freeze, T::Array[String])

    # A provider-wide quota condition, not the instrument's fault.
    sig { params(error: StandardError).returns(T::Boolean) }
    def self.rate_limit_error?(error)
      RATE_LIMIT_ERRORS.include?(error.class.name)
    end

    sig { params(error: StandardError).returns(T::Boolean) }
    def self.permanent_error?(error)
      PERMANENT_ERRORS.include?(error.class.name)
    end

    # Whether an instrument has anything new to ask its provider for.
    #
    # Never synced: yes. Synced since the latest refresh point: no. Otherwise
    # an exchange-traded instrument is still settled if it already holds the
    # candle for the session that point belongs to (the evening sync got it;
    # the morning point has nothing to add).
    sig do
      params(security: Security, latest_candle: T.nilable(Date), now: T.any(Time, ActiveSupport::TimeWithZone))
        .returns(T::Boolean)
    end
    def self.due?(security, latest_candle, now: Time.current)
      synced_at = security.last_synced_at
      return true if synced_at.nil? || latest_candle.nil?

      crypto = security.instrument_class == Instruments::InstrumentClass::Crypto
      return false if synced_at >= Calendar.last_refresh_point(now, crypto: crypto)
      return true if crypto

      latest_candle < Calendar.expected_session_date(now)
    end

    sig { returns(Result) }
    def run
      # Instruments are shared market data: with no household set, the
      # universe is every household's holdings and watchlists.
      Current.set(household: nil) { run_all }
    end

    private

    sig { returns(Result) }
    def run_all
      result = Result.new(synced: 0, failed: 0, fresh: 0, backoff: 0, deferred: 0, disabled: 0)

      securities = Universe.new.all
      links  = Router.links_for(securities, Capability::Candles)
      latest = PriceSeries.latest_provider_candle_dates(securities.map(&:id))

      due = T.let([], T::Array[[ Security, InstrumentDataLink ]])
      securities.each do |security|
        link = links[security.id]
        next if link.nil?

        if link.disabled?
          result.disabled += 1
        elsif !self.class.due?(security, latest[security.id], now: @now)
          result.fresh += 1
        elsif link.in_backoff?
          result.backoff += 1
        else
          due << [ security, link ]
        end
      end

      due = sync_crypto_batch(due, latest, result)

      due.each do |security, link|
        provider_key = T.unsafe(link).provider
        budget = @budgets[provider_key].to_i
        if budget <= 0
          result.deferred += 1
          next
        end

        # Decrement before syncing so a provider-wide rate limit inside
        # sync_one can zero the remaining budget without being overwritten.
        @budgets[provider_key] = budget - 1
        sync_one(security, link, latest[security.id], result)
        pace_for(provider_key) if @budgets[provider_key].to_i > 0
      end

      result
    end

    # Crypto instruments pinned to Tiingo that already have history top up
    # together, one request per batch. Returns what is left for the
    # per-instrument walk (first-time backfills, other providers).
    sig do
      params(due: T::Array[[ Security, InstrumentDataLink ]], latest: T::Hash[String, Date], result: T.untyped)
        .returns(T::Array[[ Security, InstrumentDataLink ]])
    end
    def sync_crypto_batch(due, latest, result)
      batch, rest = due.partition do |security, link|
        T.unsafe(link).provider == Provider::Tiingo && latest.key?(security.id) &&
          security.instrument_class == Instruments::InstrumentClass::Crypto
      end
      return rest if batch.empty?

      requests = (batch.size.to_f / Providers::Tiingo::BATCH_SIZE).ceil
      if @budgets[Provider::Tiingo].to_i < requests
        result.deferred += batch.size
        return rest
      end
      @budgets[Provider::Tiingo] = @budgets[Provider::Tiingo].to_i - requests

      begin
        answered = Providers::Tiingo.new.sync_crypto_batch(batch.to_h, since: latest)
        self.class.settle_batch!(batch, answered, result)
      rescue => e
        if self.class.rate_limit_error?(e)
          @budgets[Provider::Tiingo] = 0
          result.deferred += batch.size
          Rails.logger.warn("[MarketData::Scheduler] tiingo rate limited on the crypto batch: #{e.message}")
        else
          # Same policy as sync_one: a failed request (a timeout, a 5xx) backs
          # the batch's links off instead of aborting the run, so the other
          # providers' instruments still sync this hour. Never permanent — a
          # batch-wide failure isn't any one instrument's answer.
          batch.each { |_security, link| link.record_failure!(e.message, permanent: false) }
          result.failed += batch.size
          Rails.logger.warn("[MarketData::Scheduler] tiingo crypto batch failed: #{e.class}: #{e.message}")
        end
      end
      rest
    end

    # Records the outcome of a batched crypto request per instrument: the
    # ones Tiingo answered are synced, the ones it left out it doesn't price.
    sig do
      params(batch: T::Array[[ Security, InstrumentDataLink ]], answered: T::Array[Security], result: T.untyped).void
    end
    def self.settle_batch!(batch, answered, result = nil)
      answered_ids = answered.to_set(&:id)
      now = Time.current
      batch.each do |security, link|
        if answered_ids.include?(security.id)
          link.record_success!
          security.update_column(:last_synced_at, now)
          result.synced += 1 if result
        else
          link.record_failure!("tiingo returned no prices for #{security.ticker}", permanent: true)
          result.failed += 1 if result
        end
      end
    end

    sig { params(security: Security, link: InstrumentDataLink, since: T.nilable(Date), result: T.untyped).void }
    def sync_one(security, link, since, result)
      provider_key = T.unsafe(link).provider
      self.class.sync_candles!(security, link, since: since)
      result.synced += 1
    rescue => e
      if self.class.rate_limit_error?(e)
        # Provider-wide condition, not this instrument's fault: zero the
        # provider's remaining budget for the run and do NOT record_failure!
        # — that would push every remaining healthy instrument into
        # exponential backoff. last_synced_at stays untouched so the
        # instrument is still due next hour.
        @budgets[provider_key] = 0
        result.deferred += 1
        Rails.logger.warn("[MarketData::Scheduler] #{provider_key} rate limited; skipping its remaining budget: #{e.message}")
      else
        # Per-instrument failure: back the link off, but never touch
        # last_synced_at — the link's last_attempt_at already tracks
        # attempts, and stamping sync time on failure masked staleness in
        # the drift UI.
        link.record_failure!(e.message, permanent: self.class.permanent_error?(e))
        result.failed += 1
        Rails.logger.warn("[MarketData::Scheduler] #{security.ticker} via #{provider_key} failed: #{e.class}: #{e.message}")
      end
    end

    PACING = T.let({ Provider::AlphaVantage => 1.0, Provider::CoinGecko => 6.0,
                     Provider::Tiingo => 1.0 }.freeze,
                   T::Hash[Provider, Float])

    sig { params(provider: Provider).void }
    def pace_for(provider)
      return unless @pace

      delay = PACING[provider]
      sleep(delay) if delay
    end
  end
end
