# typed: true

module Api
  module V1
    class DashboardController < BaseController
      # The params each endpoint reads, shared with the get_dashboard MCP
      # tool and Api::ResponseCacheWarmer so all three key the same entries.
      DASHBOARD_PARAMS       = %i[broker_id from].freeze
      PORTFOLIO_CHART_PARAMS = %i[broker_id].freeze

      def index
        render_cached("dashboard", params: DASHBOARD_PARAMS, expires_in: Api::ResponseCache::WARMED_EXPIRES_IN) do
          Api::Render::Dashboard.new(params: params).index
        end
      end

      def portfolio_chart
        render_cached("dashboard_portfolio_chart", params: PORTFOLIO_CHART_PARAMS, expires_in: Api::ResponseCache::WARMED_EXPIRES_IN) do
          Api::Render::Dashboard.new(params: params).portfolio_chart
        end
      end
    end
  end
end
