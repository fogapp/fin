# typed: true

module Api
  module V1
    class PortfolioController < BaseController
      # The params each endpoint reads, shared with Api::ResponseCacheWarmer
      # so both key the same entries.
      PORTFOLIO_PARAMS   = %i[account_group_id].freeze
      PERFORMANCE_PARAMS = %i[from to benchmarks account_group_id].freeze

      def index
        render_cached("portfolio", params: PORTFOLIO_PARAMS, expires_in: Api::ResponseCache::WARMED_EXPIRES_IN) do
          Api::Render::Portfolio.new(params: params).index
        end
      end

      MAX_BENCHMARKS = 5

      # TWR + XIRR, volatility and drawdowns over an explicit window
      # (default: trailing year), plus the same figures for any benchmarks
      # named in `benchmarks` (comma-separated tickers). The window is
      # capped at 10 years — PortfolioSeries walks every day. An
      # account_group_id narrows it to that group's accounts.
      def performance
        from = params[:from].present? ? Date.iso8601(params[:from].to_s) : 1.year.ago.to_date
        to   = params[:to].present? ? Date.iso8601(params[:to].to_s) : Date.current
        from = [ from, 10.years.ago.to_date ].max

        account_ids = AccountGroups.account_ids(params[:account_group_id])
        render_cached("portfolio_performance", params: PERFORMANCE_PARAMS, expires_in: Api::ResponseCache::WARMED_EXPIRES_IN) do
          Valuation::PortfolioPerformance.call(from: from, to: to, benchmarks: benchmark_symbols, account_ids: account_ids)
        end
      end

      private

      # Ticker-shaped symbols only (BenchmarksController's rule), deduped and
      # capped — anything else is dropped rather than looked up.
      def benchmark_symbols
        params[:benchmarks].to_s.split(",").map { |s| s.strip.upcase }
          .select { |s| s.match?(BenchmarksController::TICKER_FORMAT) }
          .uniq.first(MAX_BENCHMARKS)
      end
    end
  end
end
