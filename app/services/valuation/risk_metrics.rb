# typed: strict

module Valuation
  # Pure risk math over the flow-adjusted daily returns TWR links
  # (PerformanceMetrics#daily_returns), so contributions and withdrawals
  # never read as gains or losses here either:
  #
  # - Volatility: the sample standard deviation of trading-day returns
  #   (PerformanceMetrics#trading_day_returns), annualized by √252.
  # - Drawdowns: measured on the wealth index — 1.0 on the day before the
  #   first return, compounded by each return after it — against its
  #   running peak. Max drawdown is the deepest fall, with the day the peak
  #   was set, the trough, and the first day the index regained the peak
  #   (nil while it hasn't). Current drawdown is the last day's fall.
  #
  # Too little history gives nil rather than a number nobody should trust:
  # volatility needs MIN_VOLATILITY_RETURNS trading-day returns (about a
  # month), drawdowns MIN_DRAWDOWN_RETURNS daily returns (about a week).
  #
  # No Sharpe-style ratio: Fin has no risk-free rate to measure excess
  # return against.
  class RiskMetrics
    extend T::Sig

    TRADING_DAYS_PER_YEAR = 252
    MIN_VOLATILITY_RETURNS = 20
    MIN_DRAWDOWN_RETURNS = 5

    # A wealth index within this of its peak has recovered — compounding
    # flat returns back to the peak shouldn't miss by a rounding error.
    EPSILON = 1e-9

    Drawdown = Struct.new(:depth, :peak_date, :trough_date, :recovery_date, keyword_init: true)

    sig { params(metrics: PerformanceMetrics).returns(RiskMetrics) }
    def self.for(metrics)
      new(returns: metrics.daily_returns, trading_returns: metrics.trading_day_returns)
    end

    sig do
      params(returns: T::Array[PerformanceMetrics::DatedReturn],
             trading_returns: T::Array[PerformanceMetrics::DatedReturn]).void
    end
    def initialize(returns:, trading_returns:)
      @returns         = T.let(returns.sort_by { |_, date, _| date }, T::Array[PerformanceMetrics::DatedReturn])
      @trading_returns = trading_returns
      @index           = T.let(nil, T.nilable(T::Array[[ Date, Float ]]))
    end

    # The same metrics over the returns dated in (from, to] — a trailing
    # window cut from one long series (Metrics::Definitions).
    sig { params(from: Date, to: Date).returns(RiskMetrics) }
    def within(from, to)
      inside = ->(r) { r[0] >= from && r[1] <= to }
      RiskMetrics.new(returns: @returns.select(&inside), trading_returns: @trading_returns.select(&inside))
    end

    # Annualized, as a fraction (0.15 = 15%).
    sig { returns(T.nilable(Float)) }
    def volatility
      n = @trading_returns.size
      return nil if n < MIN_VOLATILITY_RETURNS

      values   = @trading_returns.map { |_, _, r| r }
      mean     = values.sum / n
      variance = values.sum { |r| (r - mean)**2 } / (n - 1)
      Math.sqrt(variance * TRADING_DAYS_PER_YEAR)
    end

    # The deepest peak-to-trough fall, depth as a non-positive fraction
    # (-0.2 = 20% below the peak). A window that never fell has depth 0.0
    # and no dates.
    sig { returns(T.nilable(Drawdown)) }
    def max_drawdown
      return nil unless enough_for_drawdowns?

      peak_value = -Float::INFINITY
      peak_date  = T.let(nil, T.nilable(Date))
      worst      = Drawdown.new(depth: 0.0)
      index.each do |date, value|
        if value >= peak_value - EPSILON
          peak_value = [ peak_value, value ].max
          peak_date  = date
          next
        end

        depth = (value / peak_value) - 1.0
        worst = Drawdown.new(depth: depth, peak_date: peak_date, trough_date: date) if depth < worst.depth
      end
      return worst if worst.trough_date.nil?

      peak_level = T.must(index.find { |date, _| date == worst.peak_date }).last
      recovery   = index.find { |date, value| date > worst.trough_date && value >= peak_level - EPSILON }
      worst.recovery_date = recovery&.first
      worst
    end

    # How far the last day sits below the window's running peak (≤ 0).
    sig { returns(T.nilable(Float)) }
    def current_drawdown
      return nil unless enough_for_drawdowns?

      series = drawdown_series
      T.must(series.last).last
    end

    # The underwater curve: each day's fall from the running peak (≤ 0),
    # starting at 0.0 on the day before the first return.
    sig { returns(T::Array[[ Date, Float ]]) }
    def drawdown_series
      return [] unless enough_for_drawdowns?

      peak = 0.0
      index.map do |date, value|
        peak = [ peak, value ].max
        [ date, [ (value / peak) - 1.0, 0.0 ].min ]
      end
    end

    private

    sig { returns(T::Boolean) }
    def enough_for_drawdowns?
      @returns.size >= MIN_DRAWDOWN_RETURNS
    end

    sig { returns(T::Array[[ Date, Float ]]) }
    def index
      @index ||= begin
        first = T.must(@returns.first)
        level = 1.0
        points = T.let([ [ first[0], level ] ], T::Array[[ Date, Float ]])
        @returns.each do |_, date, r|
          level *= 1.0 + r
          points << [ date, level ]
        end
        points
      end
    end
  end
end
