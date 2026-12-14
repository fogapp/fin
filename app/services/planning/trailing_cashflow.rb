# typed: strict

module Planning
  # The household's last twelve closed months of cashflow — the defaults for
  # retirement spending and the annual contribution. Same definitions as the
  # Cashflow page: income is income_like, spend is spend_like (which already
  # leaves out confirmed transfers and card payments, so moving money between
  # accounts is neither spending nor saving). Closed months only, so the
  # current partial month doesn't drag either number down.
  class TrailingCashflow
    extend T::Sig

    MONTHS = 12

    sig { returns(Date) }
    attr_reader :from, :to

    sig { params(today: Date).void }
    def initialize(today: Date.current)
      @to     = T.let(today.beginning_of_month - 1.day, Date)
      @from   = T.let((@to - (MONTHS - 1).months).beginning_of_month, Date)
      @income = T.let(nil, T.nilable(Float))
      @spend  = T.let(nil, T.nilable(Float))
    end

    sig { returns(Float) }
    def income
      @income ||= ::CashTransaction.income_like.where(transaction_date: from..to).sum(:amount).to_f.round(2).to_f
    end

    # Positive dollars spent.
    sig { returns(Float) }
    def spend
      @spend ||= (-::CashTransaction.spend_like.where(transaction_date: from..to).sum(:amount).to_f).round(2).to_f
    end

    # Income kept. Can be negative in a year that drew savings down.
    sig { returns(Float) }
    def savings
      (income - spend).round(2).to_f
    end
  end
end
