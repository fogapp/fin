# typed: false

module Mcp
  module Tools
    class GetDashboard < Base
      tool_name "get_dashboard"
      description "Investment dashboard: portfolio value and chart, asset " \
                  "allocation, income series, activity, and monthly spend, " \
                  "plus allocation_drift: each asset class against the " \
                  "household's target mix and whether it is outside the band."
      annotations(read_only_hint: true, destructive_hint: false, open_world_hint: false)

      def self.call(server_context:)
        # The dashboard payload and its chart are the REST endpoints' cache
        # entries, shared as-is; drift is added on top rather than cached
        # under those keys, so the two never disagree about what an entry
        # holds.
        dashboard = cached("dashboard", Api::V1::DashboardController::DASHBOARD_PARAMS) { Api::Render::Dashboard.new(params: {}).index }
        chart     = cached("dashboard_portfolio_chart", Api::V1::DashboardController::PORTFOLIO_CHART_PARAMS) do
          Api::Render::Dashboard.new(params: {}).portfolio_chart
        end
        json_response(
          dashboard.merge("portfolio_chart" => chart["series"], "allocation_drift" => Api::Render::Allocation.new.index)
        )
      end

      def self.cached(name, params, &block)
        key = Api::ResponseCache.key(name, {}, params: params)
        JSON.parse(Api::ResponseCache.fetch_json(key, expires_in: Api::ResponseCache::WARMED_EXPIRES_IN, &block))
      end
      private_class_method :cached
    end
  end
end
