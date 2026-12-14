# typed: strict

module Valuation
  # A benchmark's price return and risk over the portfolio's window, so the
  # two can be compared side by side. An index has no flows, so its daily
  # returns are its adjusted closes' — the same PerformanceMetrics and
  # RiskMetrics math the portfolio goes through. The window opens on the
  # last close on or before `from`, the base the first return needs.
  #
  # Read-only like BenchmarksController#show: an unknown ticker or one with
  # no closes gives nil metrics, never a resolver-created instrument or a
  # price fetch.
  module BenchmarkPerformance
    extend T::Sig

    # How far before the window to look for its opening close (a window
    # starting on a long weekend still has a base).
    BASE_LOOKBACK_DAYS = 10

    sig { params(symbol: String, from: Date, to: Date).returns(T::Hash[Symbol, T.untyped]) }
    def self.call(symbol:, from:, to:)
      label = MarketData::BENCHMARKS.find { |b| b[:symbol] == symbol }&.dig(:label) || symbol
      values = closes(symbol, from, to)
      metrics = values.size >= 2 ? PerformanceMetrics.new(values: values) : nil
      twr = metrics&.twr

      {
        symbol:  symbol,
        label:   label,
        twr_pct: PortfolioPerformance.to_pct(twr),
        risk:    PortfolioPerformance.risk_payload(metrics && RiskMetrics.for(metrics))
      }
    end

    sig { params(symbol: String, from: Date, to: Date).returns(T::Hash[Date, Float]) }
    def self.closes(symbol, from, to)
      security = Instruments::Resolver.find_by_identifier(InstrumentIdentifier::Scheme::Ticker, symbol)
      return {} if security.nil?

      closes = MarketData::PriceSeries.daily_closes(security, from: from - BASE_LOOKBACK_DAYS, to: to)
      base_date, base_close = closes.reverse.find { |date, _| date <= from }
      values = closes.select { |date, _| date > from }.to_h { |date, close| [ date, close.to_f ] }
      values[base_date] = base_close.to_f if base_date && base_close
      values
    end
    private_class_method :closes
  end
end
