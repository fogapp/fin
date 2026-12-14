# typed: true

class SyncSecurityNewsJob < ApplicationJob
  extend T::Sig

  queue_as :market_data

  # Alpha Vantage requests the watchlist sweep leaves unspent each day.
  SWEEP_RESERVE = 8

  sig { params(security_id: T.nilable(String)).void }
  def perform(security_id = nil)
    return unless AlphaVantage.configured?

    # News articles are shared market data — sync anything any household watches.
    securities = security_id \
      ? Security.where(id: security_id) \
      # Shuffled, so a daily allowance smaller than the watchlist rotates
      # through it instead of always serving the same first few.
      : Security.watched_by_anyone.with_ticker.order(Arel.sql("RANDOM()"))

    # Deliberately not AlphaVantageRetries#with_alpha_vantage: this job loops
    # over many securities, so a 429 breaks out of the loop (the rest would
    # just 429 too) instead of retrying the whole job.
    securities.each do |security|
      # A sweep is background work: leave the rest of the day's allowance for
      # search and on-demand refreshes. A single requested security always runs.
      if security_id.nil? && MarketData::Quota.available(MarketData::Provider::AlphaVantage, reserve: SWEEP_RESERVE) <= 0
        Rails.logger.info("[SyncSecurityNewsJob] stopping at #{security.ticker}: Alpha Vantage allowance is down to its reserve")
        break
      end

      count = SecurityNewsSyncer.new(security).call
      Rails.logger.info("[SyncSecurityNewsJob] #{security.ticker}: #{count} articles synced")
    rescue AlphaVantage::RateLimitError => e
      Rails.logger.warn("[SyncSecurityNewsJob] rate limited on #{security.ticker}: #{e.message}")
      break
    rescue AlphaVantage::Error => e
      Rails.logger.error("[SyncSecurityNewsJob] #{security.ticker} failed: #{e.message}")
    end
  end
end
