# typed: true

module Api
  # Cron (config/recurring.yml): keeps the dashboard page's cache entries
  # filled for every household — see Api::ResponseCacheWarmer. One at a
  # time: a run that outlasts the interval is caught up by the next, not
  # doubled by it.
  class WarmResponseCacheJob < ApplicationJob
    queue_as :default

    limits_concurrency to: 1, key: -> { "warm_response_cache" }, duration: 10.minutes

    def perform
      each_household { Api::ResponseCacheWarmer.call }
    end
  end
end
