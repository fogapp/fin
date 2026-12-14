# typed: strict

module Plaid
  # What makes two investment rows "the same transaction" when their Plaid
  # ids disagree.
  #
  # `investment_transaction_id` is not stable at every institution: JPMorgan
  # re-issues it for cash-side rows (fees, interest, distributions, sweeps)
  # between fetches, and sometimes attaches or drops the cash security while
  # doing so. Deduplicating on the id alone therefore re-imported the same row
  # on every sync that fell in the overlap window. The fingerprint is the
  # content that does hold still: account, date, type, amount, quantity and
  # wording. The security is left out on purpose, since it is one of the
  # things that changes.
  #
  # Two genuinely separate transactions can share a fingerprint (two equal
  # fills on one day), so callers compare *counts* per fingerprint rather
  # than treating a match as a duplicate.
  module InvestmentFingerprint
    extend T::Sig

    Key = T.type_alias { T::Array[T.untyped] }

    sig { params(txn: T.untyped, account_id: String, code: String).returns(Key) }
    def self.of_plaid(txn, account_id:, code:)
      build(account_id, txn.date, code, txn.amount, txn.quantity, txn.name)
    end

    sig { params(row: ::InvestmentTransaction).returns(Key) }
    def self.of_row(row)
      build(row.account_id, row.trade_date, T.must(row.transaction_type).code, row.amount_usd, row.quantity,
            row.description)
    end

    # Ledger rows per fingerprint, for the given accounts and trade dates.
    sig { params(account_ids: T::Array[String], dates: T::Array[Date]).returns(T::Hash[Key, T::Array[::InvestmentTransaction]]) }
    def self.rows_by_key(account_ids:, dates:)
      ::InvestmentTransaction
        .where(account_id: account_ids, trade_date: dates)
        .includes(:transaction_type)
        .group_by { |row| of_row(row) }
    end

    sig do
      params(account_id: String, date: T.untyped, code: T.untyped, amount: T.untyped, quantity: T.untyped,
             text: T.untyped).returns(Key)
    end
    def self.build(account_id, date, code, amount, quantity, text)
      [ account_id, date.to_date, code.to_s, amount.to_d.abs.round(4), quantity.to_d.abs.round(8), text.to_s.squish ]
    end
    private_class_method :build
  end
end
