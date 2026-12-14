# typed: strict

module Valuation
  # The money the investment ledger moves across a tracked pool of
  # securities (cash is not valued, so it sits outside the pool):
  #
  #   in:  purchases (cost when known, else trade amount) and transfers-in
  #        (market value on the day — see transfer_entries)
  #   out: sales, transfers-out (market value), and the income a holding
  #        pays — dividends, distributions, coupons (it leaves as cash)
  #
  # One definition for every reader: the portfolio's performance nets them
  # per day; a holding's page keeps them apart by kind to show what went in,
  # what came out and what it paid. Amounts are signed into the pool —
  # positive in, negative out.
  module LedgerFlows
    extend T::Sig

    module Kind
      PURCHASE     = "purchase"
      SALE         = "sale"
      TRANSFER_IN  = "transfer_in"
      TRANSFER_OUT = "transfer_out"
      INCOME       = "income"
    end

    Entry = Struct.new(:date, :account_id, :kind, :amount, keyword_init: true)

    # Entries over [from, to], one per (day, account, kind) — transfers one
    # per row — optionally narrowed to accounts and to instruments.
    sig do
      params(from: Date, to: Date, account_ids: T.nilable(T::Array[String]),
             security_ids: T.nilable(T::Array[String])).returns(T::Array[Entry])
    end
    def self.entries(from:, to:, account_ids: nil, security_ids: nil)
      ledger = InvestmentTransaction.joins(:transaction_type).where(trade_date: from..to)
      ledger = ledger.where(account_id: account_ids) if account_ids
      ledger = ledger.where(security_id: security_ids) if security_ids

      entries = T.let([], T::Array[Entry])
      add = lambda do |kind, sign, sums|
        sums.each do |(date, account_id), amount|
          entries << Entry.new(date: date, account_id: account_id, kind: kind, amount: sign * amount.to_f)
        end
      end

      add.call(Kind::PURCHASE, 1.0, ledger
        .where(transaction_types: { category: ::TransactionType::Category::PURCHASE })
        .group(:trade_date, :account_id)
        .sum(Arel.sql("ABS(COALESCE(cost_usd, amount_usd, 0))")))

      add.call(Kind::SALE, -1.0, ledger
        .where(transaction_types: { category: ::TransactionType::Category::SALE })
        .group(:trade_date, :account_id)
        .sum(Arel.sql("ABS(COALESCE(amount_usd, cost_usd, 0))")))

      entries.concat(transfer_entries(ledger))

      # Income a holding pays out leaves the pool as cash: dividends, fund
      # distributions, and a bond's coupons. Interest on cash itself (no
      # security) never was in the pool. Counting dividends but not coupons
      # left a bond's coupons out of its return entirely.
      add.call(Kind::INCOME, -1.0, ledger.income.where.not(security_id: nil)
        .group(:trade_date, :account_id)
        .sum(:income_usd))

      entries
    end

    # The entries netted per day: {Date => signed flow}.
    sig do
      params(from: Date, to: Date, account_ids: T.nilable(T::Array[String]),
             security_ids: T.nilable(T::Array[String])).returns(T::Hash[Date, Float])
    end
    def self.net_by_date(from:, to:, account_ids: nil, security_ids: nil)
      entries(from: from, to: to, account_ids: account_ids, security_ids: security_ids)
        .each_with_object(Hash.new(0.0)) { |entry, flows| flows[entry.date] += entry.amount }
    end

    # Securities moved in kind cross the pool's boundary at what they're
    # worth that day — the value PortfolioSeries starts (or stops) counting
    # them at. A transfer-in carrying only the shares' old cost basis, or no
    # amount at all (a CSV's ACATS row is usually just a quantity), used to
    # enter at that basis or zero, so the gap between basis and market value
    # read as that day's return. Valued at amount_usd when the source priced
    # it, else quantity × price_usd, else quantity × the day's close (in the
    # close's current share units), else the cost basis as a last resort.
    sig { params(ledger: T.untyped).returns(T::Array[Entry]) }
    def self.transfer_entries(ledger)
      directions = {
        ::TransactionType::Category::TRANSFER_IN  => [ Kind::TRANSFER_IN, 1.0 ],
        ::TransactionType::Category::TRANSFER_OUT => [ Kind::TRANSFER_OUT, -1.0 ]
      }
      rows = ledger.where(transaction_types: { category: directions.keys })
                   .pluck(:trade_date, :account_id, "transaction_types.category", :security_id, :quantity, :price_usd,
                          :amount_usd, :cost_usd)
      return [] if rows.empty?

      securities = Security.where(id: rows.map { |r| r[3] }.compact.uniq).index_by(&:id)
      splits     = Positions::SplitAdjustment.splits_by_security(securities.keys)
      rows.map do |date, account_id, category, security_id, quantity, price, amount, cost|
        qty = quantity.to_d.abs
        value = if amount.to_d.nonzero?
          amount.to_d.abs
        elsif qty.positive? && price.to_d.positive?
          qty * price.to_d
        elsif qty.positive? && (security = securities[security_id]) &&
              (close = MarketData::PriceSeries.close_on(security, date))
          qty * Positions::SplitAdjustment.factor(splits[security_id], date) * close
        else
          cost.to_d.abs
        end
        kind, sign = directions.fetch(category)
        Entry.new(date: date, account_id: account_id, kind: kind, amount: sign * value.to_f)
      end
    end
    private_class_method :transfer_entries
  end
end
