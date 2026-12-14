# typed: true

module MarketData
  # Spot quotes every fifteen minutes (MarketData::QuoteSync): equities while
  # the market is open, crypto on every other run.
  class QuoteSyncJob < ApplicationJob
    extend T::Sig

    queue_as :market_data
    limits_concurrency to: 1, key: -> { "market_quote_sync" }

    sig { void }
    def perform
      now = Time.current
      result = MarketData::QuoteSync.run(now: now, crypto: now.min % 30 < 15)
      return if result.equities.zero? && result.crypto.zero? && result.skipped.nil?

      Rails.logger.info(
        "[MarketData::QuoteSyncJob] equities=#{result.equities} crypto=#{result.crypto}" \
        "#{result.skipped ? " skipped=#{result.skipped}" : ''}"
      )
    end
  end
end
