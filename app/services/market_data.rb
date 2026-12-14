# typed: strict

# Namespace for the market data platform (docs/instruments_platform_design.md).
# Constants live here so Zeitwerk loads them regardless of which service file
# is touched first.
module MarketData
  # A provider answered a candle request with no rows. Not a transport
  # failure: the provider doesn't price this instrument (a delisted ticker,
  # an airdropped token), so it counts toward disabling the link.
  class NoDataError < StandardError; end

  # Curated benchmarks kept fresh even when not held or watched. The sync
  # scheduler reads the tickers; the benchmarks endpoint and market summary
  # read the labels.
  BENCHMARKS = T.let([
    { symbol: "SPY", label: "S&P 500" },
    { symbol: "QQQ", label: "NASDAQ-100" },
    { symbol: "DIA", label: "Dow Jones" },
    { symbol: "IWM", label: "Russell 2000" }
  ].freeze, T::Array[T::Hash[Symbol, String]])

  BENCHMARK_TICKERS = T.let(BENCHMARKS.map { |b| b.fetch(:symbol) }.freeze, T::Array[String])
end
