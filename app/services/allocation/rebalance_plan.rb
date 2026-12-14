# typed: strict

module Allocation
  # A suggested set of trades that brings the household's asset classes back
  # to target, chosen to realize as little tax as possible. Advice only —
  # nothing here places, queues or records a trade.
  #
  # The plan is built in two steps, each simple and deterministic.
  #
  # 1. How much of each class to buy or sell (#class_moves). Targets are
  #    measured against the portfolio after any new cash, so with $10k of
  #    new cash a 60% equity target means 60% of (holdings + $10k).
  #      a. New cash first goes to the underweight classes, in proportion to
  #         how far each is below target. Cash can never overshoot: the
  #         shortfalls always add up to at least the cash.
  #      b. Then, only if some class is still outside its drift band, that
  #         class is brought back to its target exactly. Whatever that
  #         leaves unbalanced (sells outrunning buys or the reverse) is taken
  #         from, or given to, the in-band classes on the other side in
  #         proportion to how far each sits from target. Classes inside the
  #         band are otherwise left alone: trading them back to the exact
  #         target would realize gains for no reason the household asked for.
  #
  # 2. Where each class's sells come from (#pick_sells). In this order:
  #      a. holdings in tax-advantaged accounts (anything but taxable and
  #         "other"), largest first — selling there realizes no tax;
  #      b. taxable lots at a loss (or break-even), biggest loss per dollar
  #         first — these harvest a loss rather than realize a gain;
  #      c. long-term lots with a gain, smallest gain per dollar sold first;
  #      d. short-term lots with a gain, smallest gain per dollar first —
  #         last among known lots because they are taxed as ordinary income.
  #         A lot with no acquisition date is ranked (and totalled) as
  #         short-term: the conservative reading;
  #      e. lots whose cost basis Fin doesn't know, largest first — no gain
  #         can be estimated, so they go last and the plan says so.
  #    Gain "per dollar" (gain ÷ proceeds) rather than the raw gain, because
  #    a big lot with a small percentage gain is cheaper per dollar raised
  #    than a small lot that is mostly gain.
  #
  # Buys (#place_buys) spend the cash where it lands: each account's sale
  # proceeds buy underweight classes in that same account (money can't move
  # out of an IRA without consequences), tax-advantaged accounts first, and
  # new cash buys last. A buy names the account's own largest holding of the
  # class when there is one, else the household's, else just the class.
  #
  # Lots: a taxable holding's lots are its manual investment lots for that
  # account (or unassigned lots of the security), newest first up to the held
  # quantity — the older shares are the ones FIFO would already have sold.
  # Any quantity the lots don't cover is one more lot at the snapshot's
  # average cost and acquisition date.
  #
  # A loss sale is flagged as a wash-sale risk when the same security was
  # bought in any household account in the last 30 days (Tax::WashSaleScanner's
  # window), or when this plan itself buys it.
  class RebalancePlan
    extend T::Sig

    # Trades below this are noise from rounding, not advice.
    MIN_TRADE = 1.0

    TAXABLE_TREATMENTS = T.let(
      [ Account::TaxTreatment::Taxable, Account::TaxTreatment::Other ].freeze,
      T::Array[Account::TaxTreatment]
    )

    class Holding < T::Struct
      const :id, String
      const :account_id, String
      const :account_name, String
      const :tax_treatment, String
      const :tax_advantaged, T::Boolean
      const :security_id, String
      const :security_label, T.nilable(String)
      const :asset_class, String
      const :quantity, Float
      const :market_value, Float
      const :cost_basis, T.nilable(Float)
      const :acquisition_date, T.nilable(Date)

      extend T::Sig

      sig { returns(Float) }
      def price = quantity.positive? ? market_value / quantity : 0.0
    end

    class Lot < T::Struct
      const :holding, Holding
      const :key, String
      const :acquired_date, T.nilable(Date)
      const :quantity, Float
      const :cost_basis, T.nilable(Float)
      const :term, String # "short", "long" or "unknown"

      extend T::Sig

      sig { returns(Float) }
      def market_value = quantity * holding.price

      sig { returns(T.nilable(Float)) }
      def gain
        basis = cost_basis
        basis && market_value - basis
      end
    end

    # One lot's share of a sell.
    class Pick < T::Struct
      const :lot, T.nilable(Lot)
      const :holding, Holding
      const :amount, Float
      const :tier, String
    end

    sig do
      params(target: T.nilable(AllocationTarget), new_cash: T.any(Float, Integer), today: Date,
             current: Positions::CurrentPositions).void
    end
    def initialize(target: AllocationTarget.first, new_cash: 0.0, today: Date.current,
                   current: Positions::CurrentPositions.new)
      @target   = target
      @new_cash = T.let([ new_cash.to_f, 0.0 ].max, Float)
      @today    = today
      @current  = current
      @drift    = T.let(Drift.new(target: target, current: current), Drift)
    end

    sig { returns(T::Hash[Symbol, T.untyped]) }
    def call
      total = @drift.total_value
      base = { new_cash: @new_cash.round(2), total_value: total.round(2),
               post_total: (total + @new_cash).round(2),
               drift_band_pct: (@target&.band || AllocationTarget::DEFAULT_DRIFT_BAND_PCT.to_f) }
      target = @target
      return base.merge(status: "no_targets", **empty_result) if target.nil?
      return base.merge(status: "empty", **empty_result) if total + @new_cash <= 0

      sells, buys = class_moves(target)
      sell_picks  = sells.flat_map { |klass, amount| pick_sells(klass, amount) }
      sell_trades = group_sells(sell_picks)
      buy_trades  = place_buys(buys, sell_trades)
      flag_wash_sales!(sell_trades, buy_trades)

      trades = sell_trades + buy_trades
      base.merge(
        status:   trades.empty? ? "within_band" : "rebalance",
        trades:   trades,
        totals:   totals(sell_trades, buy_trades),
        classes:  after_classes(target, sell_trades, buy_trades),
        warnings: warnings(sell_trades)
      )
    end

    private

    sig { returns(T::Hash[Symbol, T.untyped]) }
    def empty_result
      { trades: [], totals: totals([], []), classes: [], warnings: [] }
    end

    # Step 1: {class => dollars to sell}, {class => dollars to buy}.
    sig { params(target: AllocationTarget).returns([ T::Hash[String, Float], T::Hash[String, Float] ]) }
    def class_moves(target)
      targets    = target.target_map
      values     = @drift.values_by_class.dup
      post_total = @drift.total_value + @new_cash
      classes    = (values.keys + targets.keys).uniq.sort
      desired    = classes.to_h { |c| [ c, targets.fetch(c, 0.0) / 100 * post_total ] }
      buys       = Hash.new(0.0)
      sells      = Hash.new(0.0)

      # a. New cash to the underweight classes, pro rata to the shortfall.
      if @new_cash.positive?
        shortfalls = classes.to_h { |c| [ c, [ desired.fetch(c) - values.fetch(c, 0.0), 0.0 ].max ] }
        short_sum  = shortfalls.values.sum
        scale      = short_sum.positive? ? [ @new_cash / short_sum, 1.0 ].min : 0.0
        shortfalls.each do |c, short|
          next unless short.positive?

          buys[c] += short * scale
          values[c] = values.fetch(c, 0.0) + short * scale
        end
      end

      # b. Out-of-band classes back to target; the imbalance spread over the
      #    in-band classes on the other side.
      band = target.band
      gap  = classes.to_h { |c| [ c, values.fetch(c, 0.0) - desired.fetch(c) ] } # + over, - under
      out  = classes.select { |c| post_total.positive? && (gap.fetch(c) / post_total * 100).abs > band + 1e-9 }
      return significant(sells, buys) if out.empty?

      out.each do |c|
        if gap.fetch(c).positive?
          sells[c] += gap.fetch(c)
        else
          buys[c] += -gap.fetch(c)
        end
      end
      sold   = out.sum(0.0) { |c| [ gap.fetch(c), 0.0 ].max }
      bought = out.sum(0.0) { |c| [ -gap.fetch(c), 0.0 ].max }
      inside = classes - out

      if bought > sold
        spread!(sells, inside.to_h { |c| [ c, [ gap.fetch(c), 0.0 ].max ] }, bought - sold)
      elsif sold > bought
        spread!(buys, inside.to_h { |c| [ c, [ -gap.fetch(c), 0.0 ].max ] }, sold - bought)
      end

      significant(sells, buys)
    end

    sig do
      params(sells: T::Hash[String, Float], buys: T::Hash[String, Float])
        .returns([ T::Hash[String, Float], T::Hash[String, Float] ])
    end
    def significant(sells, buys)
      [ sells.select { |_, v| v >= MIN_TRADE }, buys.select { |_, v| v >= MIN_TRADE } ]
    end

    # Adds `amount` across `room` ({class => headroom}) pro rata, capped by
    # each class's headroom.
    sig { params(into: T::Hash[String, Float], room: T::Hash[String, Float], amount: Float).void }
    def spread!(into, room, amount)
      total_room = room.values.sum
      return unless total_room.positive?

      scale = [ amount / total_room, 1.0 ].min
      room.each { |c, r| into[c] = into.fetch(c, 0.0) + r * scale if r.positive? }
    end

    # Step 2: which holdings and lots fund `amount` of `klass`.
    sig { params(klass: String, amount: Float).returns(T::Array[Pick]) }
    def pick_sells(klass, amount)
      picks     = T.let([], T::Array[Pick])
      remaining = amount
      in_class  = holdings.select { |h| h.asset_class == klass }

      # a. Tax-advantaged accounts: no lots needed, nothing realized.
      in_class.select(&:tax_advantaged)
              .sort_by { |h| [ -h.market_value, h.account_name, h.security_label.to_s, h.id ] }
              .each do |h|
        break if remaining < MIN_TRADE

        take = [ remaining, h.market_value ].min
        picks << Pick.new(lot: nil, holding: h, amount: take, tier: "tax_advantaged")
        remaining -= take
      end

      # b–e. Taxable lots by tier, then by gain per dollar.
      taxable_lots = in_class.reject(&:tax_advantaged).flat_map { |h| lots_for(h) }
      taxable_lots.sort_by { |l| lot_rank(l) }.each do |lot|
        break if remaining < MIN_TRADE

        take = [ remaining, lot.market_value ].min
        next unless take.positive?

        picks << Pick.new(lot: lot, holding: lot.holding, amount: take, tier: tier(lot))
        remaining -= take
      end

      picks
    end

    sig { params(lot: Lot).returns(String) }
    def tier(lot)
      gain = lot.gain
      return "unknown_basis" if gain.nil?
      return "loss" if gain <= 0
      return "long_term" if lot.term == "long"

      "short_term"
    end

    TIER_ORDER = T.let(%w[loss long_term short_term unknown_basis].each_with_index.to_h.freeze, T::Hash[String, Integer])

    sig { params(lot: Lot).returns(T::Array[T.untyped]) }
    def lot_rank(lot)
      gain  = lot.gain
      mv    = lot.market_value
      ratio = gain && mv.positive? ? gain / mv : 0.0
      # unknown basis: largest first (ratio slot carries -market value).
      ratio = -mv if gain.nil?
      [ TIER_ORDER.fetch(tier(lot)), ratio, lot.acquired_date || Date.new(1900), lot.holding.id, lot.key ]
    end

    # Lots for one taxable holding; see the class comment.
    sig { params(holding: Holding).returns(T::Array[Lot]) }
    def lots_for(holding)
      own        = manual_lots.select { |l| l.account_id == holding.account_id && l.security_id == holding.security_id }
      candidates = own.any? ? own : unassigned_lots_for(holding)

      lots = T.let([], T::Array[Lot])
      left = holding.quantity
      candidates.sort_by { |l| [ -(l.acquired_date || Date.new(1900)).jd, l.id ] }.each do |manual|
        break if left <= 1e-9

        qty   = [ manual.quantity.to_f, left ].min
        share = manual.quantity.to_f.positive? ? qty / manual.quantity.to_f : 0.0
        lots << Lot.new(holding: holding, key: manual.id, acquired_date: manual.acquired_date, quantity: qty,
                        cost_basis: manual.cost_basis.to_f * share, term: term_for(manual.acquired_date))
        left -= qty
      end

      if left > 1e-9
        basis = holding.cost_basis
        unit  = basis && holding.quantity.positive? ? basis / holding.quantity : nil
        lots << Lot.new(holding: holding, key: "#{holding.id}:rest", acquired_date: holding.acquisition_date,
                        quantity: left, cost_basis: unit && unit * left, term: term_for(holding.acquisition_date))
      end
      lots
    end

    # Unassigned lots (account_id nil) are shared between the security's
    # taxable holdings that have no lots of their own: each draws on the pool
    # in holding order, so no lot is counted twice.
    sig { params(holding: Holding).returns(T::Array[InvestmentLot]) }
    def unassigned_lots_for(holding)
      @unassigned_draws ||= T.let(compute_unassigned_draws, T.nilable(T::Hash[String, T::Array[InvestmentLot]]))
      @unassigned_draws.fetch(holding.id, [])
    end

    sig { returns(T::Hash[String, T::Array[InvestmentLot]]) }
    def compute_unassigned_draws
      draws = T.let({}, T::Hash[String, T::Array[InvestmentLot]])
      pools = manual_lots.select { |l| l.account_id.nil? }.group_by(&:security_id)
      holdings.reject(&:tax_advantaged)
              .sort_by { |h| [ -h.market_value, h.id ] }
              .each do |h|
        next if manual_lots.any? { |l| l.account_id == h.account_id && l.security_id == h.security_id }

        pool = pools[h.security_id]
        next if pool.nil? || pool.empty?

        # Newest first, as many whole lots as the holding needs.
        pool.sort_by! { |l| [ -(l.acquired_date || Date.new(1900)).jd, l.id ] }
        taken = T.let([], T::Array[InvestmentLot])
        need  = h.quantity
        while need > 1e-9 && (lot = pool.shift)
          taken << lot
          need -= lot.quantity.to_f
        end
        draws[h.id] = taken
      end
      draws
    end

    # Long-term once held more than a year (sold after the anniversary).
    sig { params(acquired: T.nilable(Date)).returns(String) }
    def term_for(acquired)
      return "unknown" if acquired.nil?

      acquired.next_year < @today ? "long" : "short"
    end

    # Picks rolled up into one sell per (account, security), in the order
    # their first lot was chosen.
    sig { params(picks: T::Array[Pick]).returns(T::Array[T::Hash[Symbol, T.untyped]]) }
    def group_sells(picks)
      picks.group_by { |p| p.holding.id }.map do |_, group|
        holding = T.must(group.first).holding
        lots = group.filter_map do |p|
          lot = p.lot
          next if lot.nil?

          share = lot.market_value.positive? ? p.amount / lot.market_value : 0.0
          basis = lot.cost_basis
          gain  = basis && p.amount - basis * share
          { acquired_date: lot.acquired_date&.iso8601, term: lot.term, quantity: (lot.quantity * share).round(6),
            proceeds: p.amount.round(2), cost_basis: basis && (basis * share).round(2), gain: gain&.round(2) }
        end
        amount = group.sum(0.0, &:amount)
        short  = lots.sum { |l| l[:term] == "long" ? 0.0 : l[:gain].to_f }
        long   = lots.sum { |l| l[:term] == "long" ? l[:gain].to_f : 0.0 }

        trade_row(holding, "sell", holding.asset_class, amount).merge(
          quantity:          holding.price.positive? ? (amount / holding.price).round(6) : nil,
          reason:            sell_reason(group.map(&:tier).uniq),
          short_term_gain:   short.round(2),
          long_term_gain:    long.round(2),
          basis_unknown:     lots.any? { |l| l[:cost_basis].nil? },
          lots:              lots,
          wash_sale:         nil
        )
      end
    end

    sig { params(tiers: T::Array[String]).returns(String) }
    def sell_reason(tiers)
      return "Tax-advantaged account: selling here realizes no tax." if tiers == [ "tax_advantaged" ]

      parts = tiers.map do |t|
        { "loss" => "harvests a loss", "long_term" => "long-term lots with the smallest gain",
          "short_term" => "short-term gain (no cheaper lot was left)",
          "unknown_basis" => "cost basis unknown, so the gain can't be estimated",
          "tax_advantaged" => "tax-advantaged" }.fetch(t)
      end
      parts.join("; ").capitalize + "."
    end

    sig do
      params(holding: T.nilable(Holding), action: String, klass: String, amount: Float,
             account: T.nilable(Holding)).returns(T::Hash[Symbol, T.untyped])
    end
    def trade_row(holding, action, klass, amount, account: holding)
      {
        action:          action,
        asset_class:     klass,
        account_id:      account&.account_id,
        account_name:    account&.account_name,
        tax_treatment:   account&.tax_treatment,
        tax_advantaged:  account&.tax_advantaged || false,
        security_id:     holding&.security_id,
        security_label:  holding&.security_label,
        amount:          amount.round(2)
      }
    end

    # Spends each account's sale proceeds (then new cash) on the classes to
    # buy; see the class comment.
    sig do
      params(buys: T::Hash[String, Float], sell_trades: T::Array[T::Hash[Symbol, T.untyped]])
        .returns(T::Array[T::Hash[Symbol, T.untyped]])
    end
    def place_buys(buys, sell_trades)
      need = buys.sort_by { |c, v| [ -v, c ] }.to_h
      by_account = sell_trades.group_by { |t| t[:account_id] }.map do |account_id, trades|
        [ T.must(holdings.find { |h| h.account_id == account_id }), trades.sum(0.0) { |t| t[:amount].to_f } ]
      end
      pools = T.let(
        by_account.sort_by { |h, _| [ h.tax_advantaged ? 0 : 1, h.account_name, h.account_id ] },
        T::Array[[ T.nilable(Holding), Float ]]
      )
      pools << [ nil, @new_cash ] if @new_cash.positive?

      result = T.let([], T::Array[T::Hash[Symbol, T.untyped]])
      pools.each do |account, cash|
        need.each do |klass, left|
          break if cash < MIN_TRADE
          next if left < MIN_TRADE

          take = [ cash, left ].min
          need[klass] = left - take
          cash -= take
          suggestion = buy_security(klass, account&.account_id)
          row = trade_row(suggestion, "buy", klass, take, account: account)
          result << row.merge(quantity: nil, reason: buy_reason(account), short_term_gain: 0.0,
                              long_term_gain: 0.0, basis_unknown: false, lots: [], wash_sale: nil)
        end
      end
      result
    end

    sig { params(account: T.nilable(Holding)).returns(String) }
    def buy_reason(account)
      return "Buy with the new cash." if account.nil?

      "Buy with the sale proceeds in #{account.account_name}."
    end

    # The account's largest holding of the class, else the household's.
    sig { params(klass: String, account_id: T.nilable(String)).returns(T.nilable(Holding)) }
    def buy_security(klass, account_id)
      in_class = holdings.select { |h| h.asset_class == klass }.sort_by { |h| [ -h.market_value, h.id ] }
      in_class.find { |h| h.account_id == account_id } || in_class.first
    end

    # Marks loss sells whose security was bought in the last 30 days (any
    # household account) or is bought by this plan.
    sig { params(sells: T::Array[T::Hash[Symbol, T.untyped]], buys: T::Array[T::Hash[Symbol, T.untyped]]).void }
    def flag_wash_sales!(sells, buys)
      losers = sells.select { |t| t[:lots].any? { |l| l[:gain].to_f.negative? } }
      return if losers.empty?

      window = Tax::WashSaleScanner::WINDOW_DAYS
      recent = InvestmentTransaction.purchases
        .where(security_id: losers.map { |t| t[:security_id] }.uniq)
        .where(trade_date: (@today - window)..@today)
        .includes(:account)
        .order(trade_date: :desc)
        .group_by(&:security_id)
      planned = buys.map { |b| b[:security_id] }.compact.to_set

      losers.each do |trade|
        purchase = recent[trade[:security_id]]&.first
        if purchase
          account = purchase.account
          trade[:wash_sale] = {
            source:           "recent_purchase",
            purchase_date:    purchase.trade_date.iso8601,
            purchase_account: account&.name,
            permanent:        account.present? && Account::RETIREMENT_TREATMENTS.include?(account.tax_treatment)
          }
        elsif planned.include?(trade[:security_id])
          trade[:wash_sale] = { source: "planned_buy", purchase_date: nil, purchase_account: nil, permanent: false }
        end
      end
    end

    sig do
      params(sells: T::Array[T::Hash[Symbol, T.untyped]], buys: T::Array[T::Hash[Symbol, T.untyped]])
        .returns(T::Hash[Symbol, Float])
    end
    def totals(sells, buys)
      short = sells.sum { |t| t[:short_term_gain].to_f }
      long  = sells.sum { |t| t[:long_term_gain].to_f }
      {
        sells:           sells.sum { |t| t[:amount].to_f }.round(2),
        buys:            buys.sum { |t| t[:amount].to_f }.round(2),
        short_term_gain: short.round(2),
        long_term_gain:  long.round(2),
        total_gain:      (short + long).round(2)
      }
    end

    sig do
      params(target: AllocationTarget, sells: T::Array[T::Hash[Symbol, T.untyped]],
             buys: T::Array[T::Hash[Symbol, T.untyped]]).returns(T::Array[T::Hash[Symbol, T.untyped]])
    end
    def after_classes(target, sells, buys)
      targets    = target.target_map
      before     = @drift.values_by_class
      post_total = @drift.total_value + @new_cash
      classes    = (before.keys + targets.keys).uniq

      classes.map do |klass|
        after = before.fetch(klass, 0.0) -
                sells.select { |t| t[:asset_class] == klass }.sum { |t| t[:amount].to_f } +
                buys.select { |t| t[:asset_class] == klass }.sum { |t| t[:amount].to_f }
        {
          asset_class:  klass,
          before_value: before.fetch(klass, 0.0).round(2),
          after_value:  after.round(2),
          after_pct:    post_total.positive? ? (after / post_total * 100).round(2) : 0.0,
          target_pct:   targets.fetch(klass, 0.0).round(2)
        }
      end.sort_by { |c| [ -c[:target_pct], -c[:after_value], c[:asset_class] ] }
    end

    sig { params(sells: T::Array[T::Hash[Symbol, T.untyped]]).returns(T::Array[String]) }
    def warnings(sells)
      out = []
      if sells.any? { |t| t[:basis_unknown] }
        out << "Some suggested sells have no known cost basis, so their gain isn't in the totals. " \
               "Add lots on the Cost Basis page for a full estimate."
      end
      if sells.any? { |t| t[:lots].any? { |l| l[:term] == "unknown" } }
        out << "Some lots have no acquisition date; their gains are counted as short-term."
      end
      if sells.any? { |t| t[:wash_sale] }
        out << "A suggested loss sale has a purchase of the same security within 30 days. " \
               "The loss may be disallowed as a wash sale."
      end
      out
    end

    # Current holdings worth something, with their account's tax character.
    sig { returns(T::Array[Holding]) }
    def holdings
      @holdings ||= T.let(load_holdings, T.nilable(T::Array[Holding]))
    end

    sig { returns(T::Array[Holding]) }
    def load_holdings
      snaps  = @current.relation.includes(:account, :security).to_a
      labels = ::SecurityLabel.by_security(snaps.map(&:security_id).uniq)

      snaps.filter_map do |s|
        mv  = s.market_value.to_f
        qty = s.quantity.to_f
        next unless mv.positive? && qty.positive?

        account   = s.account
        security  = s.security
        treatment = account.tax_treatment
        basis     = (s.cost_basis_override || s.cost_basis).to_f

        Holding.new(
          id:               s.id,
          account_id:       account.id,
          account_name:     account.name,
          tax_treatment:    treatment.serialize,
          tax_advantaged:   !TAXABLE_TREATMENTS.include?(treatment),
          security_id:      security.id,
          security_label:   labels[security.id] || security.ticker.presence || security.name.presence || security.cusip,
          asset_class:      Drift.class_label(s.asset_class),
          quantity:         qty,
          market_value:     mv,
          cost_basis:       basis.positive? ? basis : nil,
          acquisition_date: s.acquisition_date
        )
      end
    end

    sig { returns(T::Array[InvestmentLot]) }
    def manual_lots
      @manual_lots ||= T.let(
        InvestmentLot.where(security_id: holdings.map(&:security_id).uniq).to_a,
        T.nilable(T::Array[InvestmentLot])
      )
    end
  end
end
