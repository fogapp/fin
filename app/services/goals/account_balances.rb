# typed: strict

module Goals
  # Today's value of each account, for goal progress. An account with
  # current positions is worth their market value — the same rule
  # NetWorthHistory follows, so a goal funded by a brokerage account agrees
  # with the Net Worth page. Anything else is its stored balance (USD when
  # the account carries a converted one).
  module AccountBalances
    extend T::Sig

    sig { params(account_ids: T::Array[String]).returns(T::Hash[String, Float]) }
    def self.call(account_ids)
      return {} if account_ids.empty?

      positions = ::Positions::CurrentPositions.new.relation
                                               .where(account_id: account_ids)
                                               .group(:account_id)
                                               .sum(:market_value)

      ::Account.where(id: account_ids).pluck(:id, :balance_usd, :balance).to_h do |id, balance_usd, balance|
        value = positions.key?(id) ? positions[id] : (balance_usd || balance)
        [ id, value.to_f ]
      end
    end
  end
end
