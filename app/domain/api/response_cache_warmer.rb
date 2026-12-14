# typed: strict

module Api
  # Fills the response-cache entries the dashboard and Portfolio pages open
  # with, so a visit reads them instead of computing them. Before this, five of the
  # seven dashboard requests production saw in a week found the cache cold —
  # every deploy and every household write rotates the key, and nothing
  # recomputed an entry until someone was waiting on it.
  #
  # Api::WarmResponseCacheJob runs this every couple of minutes. An entry
  # that is already there costs one existence check, so a quiet household
  # costs next to nothing; the computation only runs after the key rotated
  # (a write, a deploy) or the entry expired.
  #
  # Each target is keyed exactly as its endpoint keys the request the page
  # makes — a drifted key would warm an entry nobody reads.
  # spec/domain/api/response_cache_warmer_spec.rb holds the two together.
  #
  # The performance windows are the ones the pages ask for, which the
  # browser derives from its own date: the Portfolio page's default "1Y"
  # (lib/pricePeriods.ts) and the dashboard Performance widget's year to
  # date. A browser whose day differs from the instance's asks under another
  # key and computes for itself, as before.
  module ResponseCacheWarmer
    extend T::Sig

    # `values` and `render` take no arguments and are evaluated per run, for
    # targets whose params follow today's date.
    Target = Struct.new(:name, :values, :params, :render, keyword_init: true)

    PERFORMANCE_WINDOWS = T.let([
      -> { Date.current - 1.year },
      -> { Date.current.beginning_of_year }
    ].freeze, T::Array[T.proc.returns(Date)])

    TARGETS = T.let([
      # First, so the shared portfolio series is in place for net worth.
      Target.new(
        name: "dashboard_portfolio_chart", values: -> { {} }, params: Api::V1::DashboardController::PORTFOLIO_CHART_PARAMS,
        render: -> { Api::Render::Dashboard.new.portfolio_chart }
      ),
      Target.new(
        name: "net_worth", values: -> { { range: NetWorthHistory::DEFAULT_RANGE.serialize } },
        params: Api::V1::NetWorthController::NET_WORTH_PARAMS,
        render: -> { Api::Render::NetWorth.new.index(range: NetWorthHistory::DEFAULT_RANGE) }
      ),
      Target.new(
        name: "dashboard", values: -> { {} }, params: Api::V1::DashboardController::DASHBOARD_PARAMS,
        render: -> { Api::Render::Dashboard.new.index }
      ),
      Target.new(
        name: "portfolio", values: -> { {} }, params: Api::V1::PortfolioController::PORTFOLIO_PARAMS,
        render: -> { Api::Render::Portfolio.new.index }
      ),
      *PERFORMANCE_WINDOWS.map do |from|
        Target.new(
          name: "portfolio_performance", values: -> { { from: from.call.iso8601 } },
          params: Api::V1::PortfolioController::PERFORMANCE_PARAMS,
          render: -> { Valuation::PortfolioPerformance.call(from: from.call, to: Date.current) }
        )
      end
    ].freeze, T::Array[Target])

    # Computes whichever targets the current household has no entry for.
    # Returns the names it filled.
    sig { returns(T::Array[String]) }
    def self.call
      TARGETS.filter_map do |target|
        key = Api::ResponseCache.key(target.name, target.values.call, params: target.params)
        next if Api::ResponseCache.cached?(key)

        Api::ResponseCache.fetch_json(key, expires_in: Api::ResponseCache::WARMED_EXPIRES_IN, &target.render)
        target.name
      end
    end
  end
end
