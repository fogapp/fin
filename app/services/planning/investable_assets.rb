# typed: strict

module Planning
  # The balance a retirement projection starts from: today's net worth from
  # NetWorthHistory (the same number the Net Worth page shows), less home
  # equity unless the household opts in.
  #
  # Why net worth less home equity rather than "the brokerage accounts": it is
  # the FIRE community's usual "FI net worth" — cash and investments count,
  # card balances and car loans are subtracted, and the house you live in
  # doesn't pay for groceries. Home equity is a property's value minus its
  # mortgage, so removing it takes the property and its loan out together.
  # A household that plans to downsize can include it.
  class InvestableAssets
    extend T::Sig

    sig { params(include_home_equity: T::Boolean).void }
    def initialize(include_home_equity:)
      @include_home_equity = include_home_equity
    end

    sig { returns(T::Hash[Symbol, Float]) }
    def call
      history     = ::NetWorthHistory.new(range: ::NetWorthHistory::RangeKey::ThreeMonths).call
      net_worth   = history.dig(:stats, :net_worth).to_f
      home_equity = Array(history[:properties]).sum(0.0) { |p| p[:equity].to_f }
      amount      = @include_home_equity ? net_worth : net_worth - home_equity

      {
        net_worth:   net_worth.round(2),
        home_equity: home_equity.round(2),
        amount:      amount.round(2)
      }
    end
  end
end
