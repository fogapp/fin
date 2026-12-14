# typed: strict

module Fees
  # Every fee the household paid in a window, from both ledgers, for the
  # Cashflow → Fees page.
  #
  #   cash ledger:       bank and card fees and interest (CashClassifier)
  #   investment ledger: fee rows (advisory, account, network), commission
  #                      rows, and the commission carried on a trade
  #
  # Amounts are positive for a fee paid and negative for one refunded, so a
  # sum is what the fees really cost. Transfer legs are never fees, and
  # pending rows wait until they post.
  class Report
    extend T::Sig

    # The page lists the most recent fees; totals always cover the window.
    ITEM_LIMIT = 500

    Item = Struct.new(
      :id, :source, :kind, :refund, :date, :description, :amount, :account_id, :account_name, :security_ticker,
      keyword_init: true
    )

    sig { params(from: Date, to: Date).returns(T::Hash[Symbol, T.untyped]) }
    def self.call(from:, to:)
      new(from: from, to: to).call
    end

    sig { params(from: Date, to: Date).void }
    def initialize(from:, to:)
      @from = from
      @to = to
    end

    sig { returns(T::Hash[Symbol, T.untyped]) }
    def call
      items = (cash_items + investment_items).sort_by { |i| [ i.date, i.id ] }.reverse
      paid     = items.reject(&:refund).sum(0.0, &:amount)
      refunded = -items.select(&:refund).sum(0.0, &:amount)

      {
        from:   @from.to_s,
        to:     @to.to_s,
        totals: {
          paid:      paid.round(2),
          refunded:  refunded.round(2),
          net:       (paid - refunded).round(2),
          avoidable: items.select { |i| i.kind.avoidable? }.sum(0.0, &:amount).round(2),
          count:     items.count { |i| !i.refund }
        },
        by_kind:         by_kind(items),
        by_account:      by_account(items),
        monthly:         monthly(items),
        items:           items.first(ITEM_LIMIT).map { |i| render_item(i) },
        items_truncated: items.size > ITEM_LIMIT
      }
    end

    private

    sig { returns(T::Array[Item]) }
    def cash_items
      pattern = CashClassifier::PREFILTER_PATTERN
      fee_category_ids = Category.all.select { |c| CashClassifier::FEE_CATEGORY.match?(c.name.to_s) }.map(&:id)

      CashTransaction
        .where(transaction_date: @from..@to, transfer_id: nil)
        .where("cash_transactions.pending IS NOT TRUE")
        .where(
          "cash_transactions.raw_category LIKE 'BANK\\_FEES%' OR cash_transactions.category_id IN (?) OR " \
          "cash_transactions.description ~* ? OR cash_transactions.memo ~* ?",
          fee_category_ids.presence || [ nil ], pattern, pattern
        )
        .includes(:account, :category)
        .filter_map do |t|
          match = CashClassifier.classify(amount: t.amount, description: t.description, memo: t.memo,
                                          raw_category: t.raw_category, category_name: t.category&.name)
          next unless match

          Item.new(id: t.id, source: "cash", kind: match.kind, refund: match.refund, date: t.transaction_date,
                   description: t.description.to_s, amount: -t.amount.to_f,
                   account_id: t.account_id, account_name: t.account&.name, security_ticker: nil)
        end
    end

    sig { returns(T::Array[Item]) }
    def investment_items
      rows = InvestmentTransaction
        .joins(:transaction_type)
        .where(trade_date: @from..@to)
        .includes(:account, :security, :transaction_type)

      rows.flat_map do |t|
        type = T.must(t.transaction_type)
        category = type.category
        if category == ::TransactionType::Category::FEES || type.code == "GAS"
          [ fee_row(t) ]
        elsif category == ::TransactionType::Category::COMMISSIONS
          [ investment_item(t, Kind::Commission, t.amount_usd.to_f.abs, refund: false) ]
        elsif t.commissions_usd.to_f.nonzero?
          # The commission on a trade, which otherwise hides inside its cost.
          [ investment_item(t, Kind::Commission, t.commissions_usd.to_f.abs, refund: false,
                                                                            description: commission_description(t)) ]
        else
          []
        end
      end
    end

    # Fee rows arrive unsigned (Plaid sends the absolute amount), so a refund
    # is recognized by its wording.
    sig { params(txn: InvestmentTransaction).returns(Item) }
    def fee_row(txn)
      text = txn.description.to_s
      kind = T.must(txn.transaction_type).code == "GAS" || text.match?(/\b(?:network|gas)\b/i) ? Kind::Network : Kind::Advisory
      refund = CashClassifier::REFUND.match?(text)
      amount = (txn.amount_usd || txn.commissions_usd).to_f.abs
      investment_item(txn, kind, refund ? -amount : amount, refund: refund)
    end

    sig do
      params(txn: InvestmentTransaction, kind: Kind, amount: Float, refund: T::Boolean,
             description: T.nilable(String)).returns(Item)
    end
    def investment_item(txn, kind, amount, refund:, description: nil)
      Item.new(id: txn.id, source: "investment", kind: kind, refund: refund, date: txn.trade_date,
               description: description || txn.description.presence || T.must(txn.transaction_type).code_description.to_s,
               amount: amount, account_id: txn.account_id, account_name: txn.account&.name,
               security_ticker: txn.security&.ticker)
    end

    sig { params(txn: InvestmentTransaction).returns(String) }
    def commission_description(txn)
      action = T.must(txn.transaction_type).category.to_s.downcase.presence || "trade"
      [ "Commission on #{action}", txn.security&.ticker ].compact.join(" of ")
    end

    sig { params(items: T::Array[Item]).returns(T::Array[T::Hash[Symbol, T.untyped]]) }
    def by_kind(items)
      items.group_by(&:kind).map do |kind, rows|
        {
          kind:      kind.serialize,
          label:     kind.label,
          group:     kind.group,
          avoidable: kind.avoidable?,
          hint:      kind.hint,
          count:     rows.count { |r| !r.refund },
          total:     rows.sum(0.0, &:amount).round(2),
          refunded:  -rows.select(&:refund).sum(0.0, &:amount).round(2),
          last_date: rows.reject(&:refund).map(&:date).max&.to_s
        }
      end.sort_by { |row| -row[:total] }
    end

    sig { params(items: T::Array[Item]).returns(T::Array[T::Hash[Symbol, T.untyped]]) }
    def by_account(items)
      items.group_by { |i| [ i.account_id, i.account_name ] }.map do |(id, name), rows|
        { account_id: id, account_name: name, count: rows.count { |r| !r.refund }, total: rows.sum(0.0, &:amount).round(2) }
      end.sort_by { |row| -row[:total] }
    end

    # Net fees per calendar month and group, every month of the window
    # present (zeros included) so the chart's axis is continuous.
    sig { params(items: T::Array[Item]).returns(T::Array[T::Hash[Symbol, T.untyped]]) }
    def monthly(items)
      sums = items.group_by { |i| [ i.date.strftime("%Y-%m"), i.kind.group ] }
                  .transform_values { |rows| rows.sum(0.0, &:amount) }
      months = []
      month = @from.beginning_of_month
      while month <= @to
        months << month.strftime("%Y-%m")
        month = month.next_month
      end
      months.map do |m|
        Kind::Group::ALL.to_h { |g| [ g.to_sym, sums.fetch([ m, g ], 0.0).round(2) ] }.merge(month: m)
      end
    end

    sig { params(item: Item).returns(T::Hash[Symbol, T.untyped]) }
    def render_item(item)
      {
        id:              item.id,
        source:          item.source,
        kind:            item.kind.serialize,
        label:           item.kind.label,
        group:           item.kind.group,
        refund:          item.refund,
        date:            item.date.to_s,
        description:     item.description,
        amount:          item.amount.round(2),
        account_id:      item.account_id,
        account_name:    item.account_name,
        security_ticker: item.security_ticker
      }
    end
  end
end
