# typed: strict

module Valuation
  # One holding over its whole life in this household: what it was worth
  # each day, the money put in and taken out, and what it paid.
  #
  # The value line is PortfolioSeries narrowed to the instrument, so it is
  # exactly the holding's share of the portfolio's value — custodian
  # anchoring, conversions and exits included. The money comes from
  # LedgerFlows, the definition portfolio performance uses, so
  #
  #   change in value = value − net contributions
  #   total return    = change in value + income
  #
  # agree with the portfolio's TWR and XIRR, which are computed the same way.
  #
  # Net contributions are everything that entered the holding without being
  # earned by it: purchases and transfers in, less sales and transfers out;
  # plus whatever was already there when its history begins ("carried in" —
  # shares a custodian reports that the ledger never saw arrive, valued on
  # the first day); plus the engine's own adjustments (a conversion bringing
  # shares in, a custodian exit closing them out). A reinvested dividend is
  # both income and a purchase, so it is counted in both, and the return is
  # still right: it leaves as income and comes back as a contribution.
  #
  # A private fund nobody quotes has no value to draw. It is marked
  # `priced: false` — its zeros mean "unknown", not "worthless" — and gets
  # no rates of return; the money in, the money out and the income stand.
  class HoldingHistory
    extend T::Sig

    sig { params(security: Security, to: Date).void }
    def initialize(security, to: Date.current)
      @security = security
      @to       = to
    end

    sig { returns(T::Hash[Symbol, T.untyped]) }
    def call
      first = first_activity
      return empty if first.nil? || first > @to

      # The day before anything happened is the baseline: PerformanceMetrics
      # counts no flow on a series' first day, so a purchase on it would be
      # read as value that was always there.
      from    = first - 1
      result  = PortfolioSeries.call_for_securities(security_ids: [ @security.id ], from: from, to: @to)
      entries = LedgerFlows.entries(from: from, to: @to, security_ids: [ @security.id ])
      by_account = T.let(result.by_account, T::Hash[String, T::Hash[Date, Float]])
      adjustments_by_account = T.let(result.flows_by_account, T::Hash[String, T::Hash[Date, Float]])

      values      = daily_totals(by_account, from)
      adjustments = daily_totals(adjustments_by_account, from, dense: false)
      ledger      = entries.reject { |e| e.kind == LedgerFlows::Kind::INCOME }
                           .each_with_object(Hash.new(0.0)) { |e, h| h[e.date] += e.amount }
      income      = entries.select { |e| e.kind == LedgerFlows::Kind::INCOME }
                           .each_with_object(Hash.new(0.0)) { |e, h| h[e.date] -= e.amount }

      carried_in = values.fetch(from, 0.0)
      flows = T.let(Hash.new(0.0), T::Hash[Date, Float])
      [ ledger, adjustments ].each { |h| h.each { |date, amount| flows[date] = flows.fetch(date, 0.0) + amount } }
      income.each { |date, amount| flows[date] = flows.fetch(date, 0.0) - amount }

      priced  = priced?(values)
      metrics = PerformanceMetrics.new(values: values, flows: flows)
      summary = summarize(values, entries, adjustments, carried_in, metrics)
      summary = summary.merge(twr_pct: nil, twr_annualized_pct: nil, xirr_pct: nil) unless priced

      {
        security_id:    @security.id,
        from:           from.to_s,
        to:             @to.to_s,
        priced:         priced,
        summary:        summary,
        series:         series(values, ledger, adjustments, income, carried_in),
        income_by_year: income.group_by { |date, _| date.year }
                              .map { |year, rows| { year: year, amount: rows.sum { |_, a| a }.round(2) } }
                              .sort_by { |row| row[:year] },
        income_events:  income.sort.filter_map do |date, amount|
          { date: date.to_s, amount: amount.round(2) } unless amount.round(2).zero?
        end,
        by_account:     accounts(by_account, adjustments_by_account, entries, from)
      }
    end

    private

    # The holding's history starts at its first trade, income or custodian
    # report — or the first day shares converted into it.
    sig { returns(T.nilable(Date)) }
    def first_activity
      [
        @security.investment_transactions.minimum(:trade_date),
        @security.position_snapshots.where.not(Positions::CurrentPositions::COMPUTED_PREFIX_SQL).minimum(:as_of_date),
        SecurityConversion.confirmed.where(to_security_id: @security.id).minimum(:effective_date)
      ].compact.min
    end

    # Whether the value line means anything: something valued the holding on
    # some day, or it's gone — never valued but fully sold, its zero today is
    # real and the gain is simply what the sales made.
    sig { params(values: T::Hash[Date, Float]).returns(T::Boolean) }
    def priced?(values)
      return true if values.each_value.any?(&:positive?)

      !Position.open.exists?(security_id: @security.id) &&
        !Positions::CurrentPositions.new.relation.where(security_id: @security.id).exists?([ "quantity > 0" ])
    end

    # Per-account series summed per day. Dense from `from` through `to`
    # for values (0.0 while nothing is held), sparse for flows.
    sig do
      params(by_account: T::Hash[String, T::Hash[Date, Float]], from: Date, dense: T::Boolean)
        .returns(T::Hash[Date, Float])
    end
    def daily_totals(by_account, from, dense: true)
      totals = T.let(Hash.new(0.0), T::Hash[Date, Float])
      by_account.each_value { |series| series.each { |date, v| totals[date] = totals.fetch(date, 0.0) + v if date >= from } }
      return totals.reject { |_, v| v.abs < 0.005 } unless dense

      (from..@to).to_h { |date| [ date, totals.fetch(date, 0.0).round(2).to_f ] }
    end

    sig do
      params(values: T::Hash[Date, Float], entries: T::Array[LedgerFlows::Entry],
             adjustments: T::Hash[Date, Float], carried_in: Float, metrics: PerformanceMetrics)
        .returns(T::Hash[Symbol, T.untyped])
    end
    def summarize(values, entries, adjustments, carried_in, metrics)
      by_kind = entries.group_by(&:kind).transform_values { |rows| rows.sum(0.0, &:amount) }
      kind = ->(k) { by_kind.fetch(k, 0.0).abs.round(2) }

      value       = values.fetch(@to, 0.0)
      other       = adjustments.values.sum(0.0).round(2)
      net         = (carried_in + kind.call(LedgerFlows::Kind::PURCHASE) + kind.call(LedgerFlows::Kind::TRANSFER_IN) -
                     kind.call(LedgerFlows::Kind::SALE) - kind.call(LedgerFlows::Kind::TRANSFER_OUT) + other).round(2)
      income      = kind.call(LedgerFlows::Kind::INCOME)
      change      = (value - net).round(2)
      days        = (@to - (metrics.first_date || @to)).to_i

      {
        value:              value.round(2),
        carried_in:         carried_in.round(2),
        purchases:          kind.call(LedgerFlows::Kind::PURCHASE),
        sales:              kind.call(LedgerFlows::Kind::SALE),
        transfers_in:       kind.call(LedgerFlows::Kind::TRANSFER_IN),
        transfers_out:      kind.call(LedgerFlows::Kind::TRANSFER_OUT),
        other_flows:        other,
        net_contributions:  net,
        change_in_value:    change,
        income:             income,
        total_return:       (change + income).round(2),
        twr_pct:            pct(metrics.twr),
        twr_annualized_pct: pct(metrics.twr_annualized),
        xirr_pct:           days >= PortfolioPerformance::MIN_XIRR_WINDOW_DAYS ? pct(metrics.xirr) : nil
      }
    end

    # Running totals per day, thinned to weekly beyond the daily window the
    # price charts use (each kept point is a week's last, which a running
    # total can be read off exactly).
    sig do
      params(values: T::Hash[Date, Float], ledger: T::Hash[Date, Float], adjustments: T::Hash[Date, Float],
             income: T::Hash[Date, Float], carried_in: Float).returns(T::Array[T::Hash[Symbol, T.untyped]])
    end
    def series(values, ledger, adjustments, income, carried_in)
      contributed = carried_in
      earned      = 0.0
      rows = values.keys.sort.each_with_index.map do |date, i|
        unless i.zero?
          contributed += ledger.fetch(date, 0.0) + adjustments.fetch(date, 0.0)
          earned      += income.fetch(date, 0.0)
        end
        [ date, values.fetch(date), contributed, earned ]
      end

      MarketData::Downsample.weekly_beyond_window(rows).map do |date, value, net, inc|
        { date: date.to_s, value: value.round(2), net_contributions: net.round(2), income: inc.round(2) }
      end
    end

    # The same totals per account the holding has been in, largest first.
    sig do
      params(by_account: T::Hash[String, T::Hash[Date, Float]], adjustments: T::Hash[String, T::Hash[Date, Float]],
             entries: T::Array[LedgerFlows::Entry], from: Date).returns(T::Array[T::Hash[Symbol, T.untyped]])
    end
    def accounts(by_account, adjustments, entries, from)
      ids   = (by_account.keys + entries.map(&:account_id)).uniq
      names = Account.where(id: ids).pluck(:id, :name).to_h

      ids.filter_map do |account_id|
        next unless names.key?(account_id)

        series = by_account.fetch(account_id, {})
        own    = entries.select { |e| e.account_id == account_id }
        income = -own.select { |e| e.kind == LedgerFlows::Kind::INCOME }.sum(0.0, &:amount)
        net    = series.fetch(from, 0.0) +
                 own.reject { |e| e.kind == LedgerFlows::Kind::INCOME }.sum(0.0, &:amount) +
                 adjustments.fetch(account_id, {}).sum { |date, v| date > from ? v : 0.0 }
        value  = series.fetch(@to, 0.0)

        {
          account_id:        account_id,
          account_name:      names[account_id],
          value:             value.round(2),
          net_contributions: net.round(2),
          change_in_value:   (value - net).round(2),
          income:            income.round(2)
        }
      end.sort_by { |row| -row[:value] }
    end

    sig { params(value: T.nilable(Float)).returns(T.nilable(Float)) }
    def pct(value)
      value.nil? ? nil : (value * 100).round(2).to_f
    end

    sig { returns(T::Hash[Symbol, T.untyped]) }
    def empty
      {
        security_id: @security.id, from: nil, to: @to.to_s, priced: true,
        summary: nil, series: [], income_by_year: [], income_events: [], by_account: []
      }
    end
  end
end
