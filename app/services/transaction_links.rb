# typed: strict

# Links from cash transactions to their paperwork in other apps
# (TransactionLink): Add and Remove are the write paths, and each leaves a
# line on the activity timeline, worded here so the two read alike.
module TransactionLinks
  extend T::Sig

  # Who did it, for the timeline: the app whose token it was, else the person.
  sig { params(source_app: T.nilable(String), by: T.nilable(User)).returns(String) }
  def self.actor(source_app, by)
    source_app.presence || by&.name.presence || by&.email.presence || "Someone"
  end

  sig { params(transaction: CashTransaction).returns(String) }
  def self.describe(transaction)
    "#{transaction.description.to_s.truncate(60).presence || 'a transaction'} " \
      "(#{transaction.transaction_date}, #{format('%.2f', transaction.amount)})"
  end

  sig { params(link: TransactionLink).returns(T::Hash[String, T.untyped]) }
  def self.payload(link)
    {
      "link_id" => link.id, "app" => link.app, "kind" => link.kind, "external_id" => link.external_id,
      "label" => link.label, "url" => link.url, "source_app" => link.source_app
    }
  end
end
