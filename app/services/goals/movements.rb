# typed: strict

module Goals
  # Confirmed transfers touching a set of accounts since a date, each resolved
  # to the account the money left and the account it reached. A pair's sides
  # each name their own transaction's account; a one-sided transfer's missing
  # side is its counterparty account (the external or unsynced account the
  # money went to or came from).
  #
  # Only kind "transfer": a card or loan payment pays down a debt rather than
  # saving. Unconfirmed candidates don't count, and neither do dismissed ones
  # (a TransferDismissal never becomes a transfer row) — contribution history
  # is what the household has confirmed, nothing guessed.
  module Movements
    extend T::Sig

    class Movement < T::Struct
      const :amount, Float
      const :from_account_id, T.nilable(String)
      const :to_account_id, T.nilable(String)
      const :moved_on, Date
    end

    LEGS_SQL = T.let(<<~SQL.squish.freeze, String)
      LEFT JOIN cash_transactions fc
        ON transfers.from_transaction_type = 'CashTransaction' AND fc.id = transfers.from_transaction_id
      LEFT JOIN investment_transactions fi
        ON transfers.from_transaction_type = 'InvestmentTransaction' AND fi.id = transfers.from_transaction_id
      LEFT JOIN cash_transactions tc
        ON transfers.to_transaction_type = 'CashTransaction' AND tc.id = transfers.to_transaction_id
      LEFT JOIN investment_transactions ti
        ON transfers.to_transaction_type = 'InvestmentTransaction' AND ti.id = transfers.to_transaction_id
    SQL

    FROM_ACCOUNT = T.let(
      "COALESCE(fc.account_id, fi.account_id, " \
      "CASE WHEN transfers.from_transaction_id IS NULL THEN transfers.counterparty_account_id END)",
      String
    )
    TO_ACCOUNT = T.let(
      "COALESCE(tc.account_id, ti.account_id, " \
      "CASE WHEN transfers.to_transaction_id IS NULL THEN transfers.counterparty_account_id END)",
      String
    )
    # The day the money arrived, falling back to the day it left.
    MOVED_ON = T.let("COALESCE(tc.transaction_date, ti.trade_date, fc.transaction_date, fi.trade_date)", String)

    sig { params(account_ids: T::Array[String], from: Date).returns(T::Array[Movement]) }
    def self.call(account_ids, from:)
      return [] if account_ids.empty?

      ::Transfer.confirmed
                .where(kind: ::Transfer::Kind::Transfer)
                .joins(LEGS_SQL)
                .where("#{MOVED_ON} >= ?", from)
                .where("#{FROM_ACCOUNT} IN (:ids) OR #{TO_ACCOUNT} IN (:ids)", ids: account_ids)
                .pluck(Arel.sql("transfers.amount"), Arel.sql(FROM_ACCOUNT), Arel.sql(TO_ACCOUNT), Arel.sql(MOVED_ON))
                .map do |amount, from_id, to_id, moved_on|
                  Movement.new(amount: amount.to_f, from_account_id: from_id, to_account_id: to_id, moved_on: moved_on)
                end
    end
  end
end
