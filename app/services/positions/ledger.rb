# typed: strict

module Positions
  # Net quantity and cost for one (account, instrument) pair, read off the
  # FULL position-affecting ledger. The one definition behind both the
  # positions table (Rebuild) and the synthesized computed: snapshots
  # (RecalculatePositionService), so the two can never net differently.
  module Ledger
    extend T::Sig

    Totals = Struct.new(:quantity, :cost, :first_acquired_on, keyword_init: true)

    # Quantities and costs are normalized with ABS: providers disagree on
    # whether a sale's quantity/cost is negative. An acquisition's cost
    # prefers cost_usd, then amount_usd.
    #
    # A disposal relieves its own cost_usd when the source reports one (a
    # custodian's basis for the shares sold). Without one it relieves the
    # average cost of what was held at the time — never its proceeds: Plaid
    # and Coinbase sales carry only amount_usd, and relieving that took a
    # gain out of the remaining shares' basis (buy 10 for $1,000, sell 5 for
    # $750, and the 5 left were carried at $250). Cost never goes below zero.
    COST_SQL = "ABS(COALESCE(cost_usd, amount_usd, 0))"
    # Cost of the rows in a group that carry their own cost_usd.
    REPORTED_COST_SQL = "COALESCE(SUM(ABS(cost_usd)), 0)"
    # Quantity of the rows in a group that don't — relieved at average cost.
    UNCOSTED_QTY_SQL  = "COALESCE(SUM(CASE WHEN cost_usd IS NULL THEN quantity END), 0)"

    # Quantities are in the instrument's current share units (see
    # SplitAdjustment): 10 shares bought before a 4:1 split net as 40, the
    # units the custodian reports and adjusted closes are quoted in.
    sig { params(account_id: String, security_id: String).returns(Totals) }
    def self.totals(account_id:, security_id:)
      by_pair = totals_by_pair(InvestmentTransaction.where(account_id: account_id, security_id: security_id))
      by_pair.fetch([ account_id, security_id ]) { empty_totals }
    end

    # totals for every (account, instrument) pair in `transactions`, keyed
    # [account_id, security_id], in two grouped reads however many pairs
    # there are — the nightly rebuild walks every pair a household has.
    sig { params(transactions: ActiveRecord::Relation).returns(T::Hash[[ String, String ], Totals]) }
    def self.totals_by_pair(transactions)
      ledger = transactions.joins(:transaction_type)
                           .where(transaction_types: { category: Rebuild::POSITION_CATEGORIES })
      inbound = Arel.sql(InvestmentTransaction.sanitize_sql_array(
        [ "transaction_types.category IN (?)", Rebuild::INBOUND_CATEGORIES ]
      ))

      # One row per pair, direction and day: [account_id, security_id,
      # inbound?, trade_date, quantity, cost (inbound) / reported cost
      # (outbound), quantity without a reported cost].
      days = ledger.group(:account_id, :security_id, inbound, :trade_date)
                   .pluck(:account_id, :security_id, inbound, :trade_date, Arel.sql("COALESCE(SUM(quantity), 0)"),
                          Arel.sql("COALESCE(SUM(#{COST_SQL}), 0)"), Arel.sql(REPORTED_COST_SQL), Arel.sql(UNCOSTED_QTY_SQL))
      splits = SplitAdjustment.splits_by_security(days.map { |row| row[1] }.uniq)

      days.group_by { |row| row.first(2) }.to_h do |pair, rows|
        factor = ->(date) { SplitAdjustment.factor(splits[pair.last], date) }
        # Net split-adjusted quantity per direction, ABS'd as a whole.
        bought = rows.select { |r| r[2] }.sum(BigDecimal("0")) { |r| r[4].to_d * factor.call(r[3]) }.abs
        sold   = rows.reject { |r| r[2] }.sum(BigDecimal("0")) { |r| r[4].to_d * factor.call(r[3]) }.abs
        first_acquired_on = rows.select { |r| r[2] }.map { |r| r[3] }.min

        [ pair, Totals.new(quantity: bought - sold, cost: replay_cost(rows, factor), first_acquired_on: first_acquired_on) ]
      end
    end

    # The pair's remaining cost, walked day by day (acquisitions before
    # disposals on the same day) so a disposal without a reported cost
    # relieves the average cost of what was held at that point.
    sig { params(rows: T::Array[T::Array[T.untyped]], factor: T.proc.params(date: Date).returns(BigDecimal)).returns(BigDecimal) }
    def self.replay_cost(rows, factor)
      held = BigDecimal("0")
      cost = BigDecimal("0")
      rows.sort_by { |r| [ r[3], r[2] ? 0 : 1 ] }.each do |_, _, is_inbound, date, qty, inbound_cost, reported, uncosted|
        quantity = (qty.to_d * factor.call(date)).abs
        if is_inbound
          # `held` runs signed, like the quantity it totals: below zero, the
          # ledger has sold shares it never saw bought (history before the
          # ledger began, or a short). Shares that only bring it back to zero
          # aren't held afterwards, so they add no basis.
          owed = [ -held, BigDecimal("0") ].max
          kept = [ quantity - owed, BigDecimal("0") ].max
          cost += quantity.positive? ? inbound_cost.to_d * kept / quantity : inbound_cost.to_d
          held += quantity
        else
          averaged = (uncosted.to_d * factor.call(date)).abs
          relief = reported.to_d + (held.positive? ? cost * [ averaged, held ].min / held : BigDecimal("0"))
          cost = [ cost - relief, BigDecimal("0") ].max
          held -= quantity
          # Nothing left holds the basis a reported cost failed to relieve.
          cost = BigDecimal("0") unless held.positive?
        end
      end
      cost
    end
    private_class_method :replay_cost

    sig { returns(Totals) }
    def self.empty_totals
      Totals.new(quantity: BigDecimal("0"), cost: BigDecimal("0"), first_acquired_on: nil)
    end
    private_class_method :empty_totals
  end
end
