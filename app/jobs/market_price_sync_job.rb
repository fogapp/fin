# typed: true

# The candle sync, hourly. Every run asks MarketData::Scheduler which
# instruments are due and spends requests only on those, so running it again
# — the seeded "Market data sync" workflow of each household, a manual run —
# costs nothing when there is nothing new to fetch. What one hour's provider
# allowance can't cover, the next hour's run continues.
class MarketPriceSyncJob < ApplicationJob
  extend T::Sig

  # Its own queue, on the heavy worker rather than the fast pool
  # (config/queue.yml): the scheduler paces provider calls with in-thread
  # sleeps, which would otherwise pin one of the fast pool's three threads
  # for minutes.
  queue_as :market_data
  # Overlapping runs would both walk the same due list.
  limits_concurrency to: 1, key: -> { "market_price_sync" }

  sig { void }
  def perform
    sync_started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    result = MarketData::Scheduler.new.run
    duration_ms = (Process.clock_gettime(Process::CLOCK_MONOTONIC) - sync_started) * 1000
    Rails.logger.info(
      "[MarketPriceSyncJob] synced=#{result.synced} failed=#{result.failed} fresh=#{result.fresh} " \
      "backoff=#{result.backoff} deferred=#{result.deferred} disabled=#{result.disabled}"
    )
    report_gauges(result)

    # An hourly run that found everything fresh is not an event worth a
    # timeline entry per household.
    return unless result.attempted?

    each_household do |household|
      Activity.record(
        source: "market_prices", event: "sync.completed",
        severity: result.failed.positive? ? Severity::Warning : Severity::Info,
        summary: summary(result),
        payload: { synced: result.synced, failed: result.failed, skipped: result.skipped,
                   fresh: result.fresh, backoff: result.backoff, deferred: result.deferred,
                   disabled: result.disabled },
        duration_ms: duration_ms, household_id: household.id
      )
    end
  end

  private

  sig { params(result: T.untyped).returns(String) }
  def summary(result)
    parts = [ "#{result.synced} instruments" ]
    parts << "#{result.failed} failed" if result.failed.positive?
    parts << "#{result.backoff} in backoff" if result.backoff.positive?
    parts << "#{result.deferred} waiting on the provider's hourly allowance" if result.deferred.positive?
    "Market data sync: #{parts.join(', ')}"
  end

  # What a Glass monitor watches: instruments still owed a price after a run.
  sig { params(result: T.untyped).void }
  def report_gauges(result)
    glass = T.unsafe(Glass)
    glass.gauge("market_data.instruments_pending", result.skipped + result.failed)
    glass.gauge("market_data.links_disabled", result.disabled)
  end
end
