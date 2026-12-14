# typed: strict

module Metrics
  module Definitions
    # Annualized volatility of the portfolio's flow-adjusted daily returns
    # over the trailing year.
    class PortfolioVolatility < PortfolioRisk
      key :portfolio_volatility
      label "Portfolio volatility"
      description "Annualized volatility of daily portfolio returns over the trailing 12 months. " \
                  "Contributions and withdrawals are not counted as gains or losses."
      unit Unit::Percent
      granularity Granularity::Month
      value_type ValueType::Level
      direction Direction::DownGood
      group Group::Investments

      private

      sig { override.params(risk: ::Valuation::RiskMetrics).returns(T.nilable(Float)) }
      def measure(risk)
        risk.volatility
      end
    end
  end
end
