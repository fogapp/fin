# typed: true

# Company fundamentals from Alpha Vantage. With a security id: that one
# instrument (a new watch, a manual refresh). With none: the daily sweep,
# which fills in missing overviews and renews the oldest for tracked
# equities — fundamentals used to refresh only when someone pressed Refresh.
class SyncSecurityOverviewJob < ApplicationJob
  extend T::Sig

  include AlphaVantageRetries

  queue_as :market_data

  # Overviews change quarterly; a month is fresh enough.
  STALE_AFTER = 30.days
  # A few a day keeps a free key's allowance for search and news.
  SWEEP_LIMIT = 5
  SWEEP_RESERVE = 12
  OVERVIEW_CLASSES = [ Instruments::InstrumentClass::Equity, Instruments::InstrumentClass::Etf ].freeze

  sig { params(security_id: T.nilable(String)).void }
  def perform(security_id = nil)
    return sweep if security_id.nil?

    with_alpha_vantage(security_id) do
      security = Security.find(security_id)
      if security.security_type == Security::CRYPTO_TYPE
        Rails.logger.info("[SyncSecurityOverviewJob] #{security.ticker}: skipping crypto security")
        next
      end
      SecurityOverviewSyncer.new(security).call
      Rails.logger.info("[SyncSecurityOverviewJob] #{security.ticker}: overview synced")
    end
  end

  private

  sig { void }
  def sweep
    return unless AlphaVantage.configured?

    candidates = Current.set(household: nil) { MarketData::Universe.new.tracked }
      .select { |security| OVERVIEW_CLASSES.include?(security.instrument_class) }
    fetched_at = SecurityOverview.where(security_id: candidates.map(&:id)).pluck(:security_id, :fetched_at).to_h
    due = candidates
      .select { |security| fetched_at[security.id].nil? || fetched_at[security.id] < STALE_AFTER.ago }
      .sort_by { |security| fetched_at[security.id] || Time.at(0) }
      .first(SWEEP_LIMIT)

    due.each do |security|
      break if MarketData::Quota.available(MarketData::Provider::AlphaVantage, reserve: SWEEP_RESERVE) <= 0

      SecurityOverviewSyncer.new(security).call
      Rails.logger.info("[SyncSecurityOverviewJob] #{security.ticker}: overview synced")
    rescue AlphaVantage::RateLimitError => e
      Rails.logger.warn("[SyncSecurityOverviewJob] rate limited on #{security.ticker}: #{e.message}")
      break
    rescue AlphaVantage::Error => e
      Rails.logger.error("[SyncSecurityOverviewJob] #{security.ticker} failed: #{e.message}")
    end
  end
end
