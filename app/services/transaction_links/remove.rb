# typed: strict

module TransactionLinks
  # Takes a link off its transaction. Who may is the token's question
  # (ApiToken#may_remove_link?), asked before this is called.
  class Remove
    extend T::Sig

    sig { params(link: TransactionLink, source_app: T.nilable(String), by: T.nilable(User)).void }
    def self.call(link, source_app:, by:)
      transaction = T.must(link.cash_transaction)
      link.destroy!
      Activity.record(
        source: "transaction_link", event: "link.removed", subject: transaction,
        household_id: transaction.household_id,
        summary: "#{TransactionLinks.actor(source_app, by)} removed the link from " \
                 "#{TransactionLinks.describe(transaction)} to #{link.app}: #{link.label}",
        payload: TransactionLinks.payload(link)
      )
    end
  end
end
