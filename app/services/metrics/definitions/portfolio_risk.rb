# typed: strict

module Metrics
  module Definitions
    # Shared shape of the portfolio risk stats: one value per month, the
    # trailing-year figure as of that month's end (today, for the current
    # month), cut from a single flow-adjusted return series
    # (Valuation::PortfolioPerformance.metrics) that starts a year before
    # the first month so every window is full. Months with too little
    # history for the figure (Valuation::RiskMetrics' thresholds) are nil.
    class PortfolioRisk < Definition
      TRAILING = T.let(1.year, ActiveSupport::Duration)

      sig { override.params(from: Date, to: Date).returns(T::Hash[Date, T.untyped]) }
      def series(from:, to:)
        months = (from.beginning_of_month..to).select { |d| d.day == 1 }
        return {} if months.empty?

        metrics = ::Valuation::PortfolioPerformance.metrics(from: months.first - TRAILING, to: to)
        risk = metrics && ::Valuation::RiskMetrics.for(metrics)

        months.to_h do |month|
          window_end = [ month.end_of_month, to ].min
          value = risk && measure(risk.within(window_end - TRAILING, window_end))
          [ month, value.nil? ? nil : (value * 100).round(2) ]
        end
      end

      sig { override.returns(T.nilable(Date)) }
      def earliest_date
        ::PositionSnapshot.minimum(:as_of_date)
      end

      private

      # The figure in fraction form (0.15 = 15%), nil when undefined.
      sig { overridable.params(risk: ::Valuation::RiskMetrics).returns(T.nilable(Float)) }
      def measure(risk)
        raise NotImplementedError, "#{self.class.name} must implement #measure"
      end
    end
  end
end
