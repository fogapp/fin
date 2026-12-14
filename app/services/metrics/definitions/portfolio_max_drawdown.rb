# typed: strict

module Metrics
  module Definitions
    # The deepest peak-to-trough fall of the portfolio's flow-adjusted
    # wealth index within the trailing year, in (negative) percent.
    class PortfolioMaxDrawdown < PortfolioRisk
      key :portfolio_max_drawdown
      label "Portfolio max drawdown"
      description "Deepest peak-to-trough fall in the trailing 12 months, measured on returns, so " \
                  "contributions and withdrawals don't count."
      unit Unit::Percent
      granularity Granularity::Month
      value_type ValueType::Level
      direction Direction::UpGood
      group Group::Investments

      private

      sig { override.params(risk: ::Valuation::RiskMetrics).returns(T.nilable(Float)) }
      def measure(risk)
        risk.max_drawdown&.depth
      end
    end
  end
end
