# typed: strict

module Valuation
  # Assembles PerformanceMetrics inputs for the household portfolio: the
  # honest daily value series (PortfolioSeries) plus dated external flows
  # from the investment ledger (LedgerFlows: purchases and transfers in;
  # sales, transfers out and income paid out).
  #
  # `account_ids` narrows both halves to a set of accounts (an account
  # group): the series values only those accounts' holdings, and only their
  # ledger rows count as flows, so money moving between a group's account
  # and one outside it crosses the group's boundary like any other flow.
  class PortfolioPerformance
    extend T::Sig

    sig do
      params(
        from: Date, to: Date, benchmarks: T::Array[String], account_ids: T.nilable(T::Array[String])
      ).returns(T::Hash[Symbol, T.untyped])
    end
    def self.call(from:, to: Date.current, benchmarks: [], account_ids: nil)
      # The household's shared run: the trailing year is the window the
      # dashboard chart, net worth and the Portfolio page's history all
      # value too, so this reads theirs instead of running the engine again.
      metrics = self.metrics(from: from, to: to, account_ids: account_ids, shared: true)
      return empty_payload(from, to, benchmarks) if metrics.nil?

      first = T.must(metrics.first_date)
      last  = T.must(metrics.last_date)
      window_days = (last - first).to_i
      twr = sane(metrics.twr)
      # A TWR suppressed as implausible means a broken value series, and
      # the drawdowns would be measured on the same break.
      risk = twr.nil? ? nil : RiskMetrics.for(metrics)

      {
        from:               first.to_s,
        to:                 last.to_s,
        start_value:        metrics.start_value&.round(2),
        end_value:          metrics.end_value&.round(2),
        net_external_flows: metrics.net_flows.round(2),
        twr_pct:            to_pct(twr),
        twr_annualized_pct: to_pct(sane(metrics.twr_annualized)),
        # XIRR is an annualized rate by construction — over a few weeks it
        # extrapolates noise into three-digit rates, so short windows skip it.
        xirr_pct:           window_days >= MIN_XIRR_WINDOW_DAYS ? to_pct(sane(metrics.xirr)) : nil,
        risk:               risk_payload(risk),
        drawdown_series:    (risk&.drawdown_series || []).map { |date, dd| { date: date.to_s, pct: to_pct(dd) } },
        benchmarks:         benchmarks.map { |symbol| BenchmarkPerformance.call(symbol: symbol, from: first, to: last) }
      }
    end

    # The daily values and external flows over the window as
    # PerformanceMetrics, or nil with fewer than two values. Shared with
    # the Stats risk metrics, which slice one long series into trailing
    # windows. `account_ids` narrows both halves to an account group.
    # `shared:` reads the series from SharedPortfolioSeries — for windows
    # other readers ask for too, not the long one-off windows a metric
    # backfill walks.
    sig do
      params(from: Date, to: Date, account_ids: T.nilable(T::Array[String]), shared: T::Boolean)
        .returns(T.nilable(PerformanceMetrics))
    end
    def self.metrics(from:, to: Date.current, account_ids: nil, shared: false)
      series = if shared
        SharedPortfolioSeries.with_flows(from: from, to: to, account_ids: account_ids)
      else
        PortfolioSeries.call_with_flows(from: from, to: to, account_ids: account_ids)
      end
      values = T.let(series[:values].transform_keys { |d| Date.parse(d) }, T::Hash[Date, Float])
      return nil if values.size < 2

      # The engine's own adjustments (a custodian exit, a holding dropping
      # out when its prices stop) change the value with no ledger trade;
      # counting them as flows keeps them from reading as gains or losses.
      external = flows(from, to, account_ids)
      series[:flows].each { |date, amount| external[date] = external.fetch(date, 0.0) + amount }

      PerformanceMetrics.new(values: values, flows: external)
    end

    # Volatility and drawdowns in percentage points, dates as ISO strings.
    # Each field is nil on its own when the window is too short for it.
    sig { params(risk: T.nilable(RiskMetrics)).returns(T::Hash[Symbol, T.untyped]) }
    def self.risk_payload(risk)
      drawdown = risk&.max_drawdown
      {
        volatility_pct:       to_pct(risk&.volatility),
        max_drawdown:         drawdown && {
          pct:           to_pct(drawdown.depth),
          peak_date:     drawdown.peak_date&.to_s,
          trough_date:   drawdown.trough_date&.to_s,
          recovery_date: drawdown.recovery_date&.to_s
        },
        current_drawdown_pct: to_pct(risk&.current_drawdown)
      }
    end

    MIN_XIRR_WINDOW_DAYS = 90

    # Portfolio-level returns beyond ±1000% almost always mean the value
    # series is broken (a price backfill gap valuing the portfolio near
    # zero for part of the window), not a real return — suppress rather
    # than display nonsense.
    MAX_PLAUSIBLE_RETURN = T.let(10.0, Float)

    sig { params(value: T.nilable(Float)).returns(T.nilable(Float)) }
    def self.sane(value)
      value.nil? || value.abs > MAX_PLAUSIBLE_RETURN ? nil : value
    end
    private_class_method :sane

    # The ledger's flows across the pool, netted per day — LedgerFlows
    # holds the definition the holding page shares.
    sig { params(from: Date, to: Date, account_ids: T.nilable(T::Array[String])).returns(T::Hash[Date, Float]) }
    def self.flows(from, to, account_ids = nil)
      LedgerFlows.net_by_date(from: from, to: to, account_ids: account_ids)
    end
    private_class_method :flows

    sig { params(value: T.nilable(Float)).returns(T.nilable(Float)) }
    def self.to_pct(value)
      value.nil? ? nil : (value * 100).round(2).to_f
    end

    sig { params(from: Date, to: Date, benchmarks: T::Array[String]).returns(T::Hash[Symbol, T.untyped]) }
    def self.empty_payload(from, to, benchmarks)
      {
        from: from.to_s, to: to.to_s,
        start_value: nil, end_value: nil, net_external_flows: 0.0,
        twr_pct: nil, twr_annualized_pct: nil, xirr_pct: nil,
        risk: risk_payload(nil), drawdown_series: [],
        benchmarks: benchmarks.map { |symbol| BenchmarkPerformance.call(symbol: symbol, from: from, to: to) }
      }
    end
    private_class_method :empty_payload
  end
end
