# typed: strict

module TransactionLinks
  # Attaches a link to a transaction: where its paperwork lives in another
  # app (TransactionLink). The one write path, for a person's token and an
  # app's filing token alike.
  #
  # `source_app` is the token's app, never the request's word, and with the
  # link's `source_key` it makes the create idempotent: an app that files the
  # same receipt twice gets the link it made the first time (created: false)
  # rather than a second chip. The unique index backs that against two
  # requests racing; the transaction's row lock backs the per-transaction
  # cap the same way.
  class Add
    extend T::Sig

    # The key already names a link on a different transaction. Moving it is
    # a delete and a create, so that nothing is re-pointed by accident.
    class KeyTaken < StandardError; end

    class Result < T::Struct
      const :link, TransactionLink
      const :created, T::Boolean
    end

    ATTRIBUTES = T.let(%i[app kind external_id label url source_key].freeze, T::Array[Symbol])

    sig do
      params(transaction: CashTransaction, attributes: T.untyped, source_app: T.nilable(String), by: T.nilable(User))
        .returns(Result)
    end
    def self.call(transaction, attributes, source_app:, by:)
      attrs = normalize(attributes)
      key = attrs[:source_key]

      existing = find_existing(transaction, source_app, key)
      return replayed(existing, transaction) if existing

      link = T.let(nil, T.nilable(TransactionLink))
      begin
        # requires_new: the unique index may refuse the insert, and the
        # rescue below must still be able to query.
        transaction.with_lock(requires_new: true) do
          link = transaction.transaction_links.create!(
            **attrs, household_id: transaction.household_id, source_app: source_app, created_by: by
          )
        end
      rescue ActiveRecord::RecordNotUnique
        # Lost a race with the same (source_app, source_key): the winner's
        # link is the answer.
        winner = find_existing(transaction, source_app, key)
        raise if winner.nil?

        return replayed(winner, transaction)
      end

      record(T.must(link), transaction, by)
      Result.new(link: T.must(link), created: true)
    end

    # The link this (source_app, source_key) already made in the
    # transaction's household, if any. A link with no key is never a repeat.
    sig do
      params(transaction: CashTransaction, source_app: T.nilable(String), key: T.nilable(String))
        .returns(T.nilable(TransactionLink))
    end
    def self.find_existing(transaction, source_app, key)
      return nil if key.nil?

      TransactionLink.unscoped.find_by(household_id: transaction.household_id, source_app: source_app, source_key: key)
    end
    private_class_method :find_existing

    sig { params(existing: TransactionLink, transaction: CashTransaction).returns(Result) }
    def self.replayed(existing, transaction)
      if existing.cash_transaction_id != transaction.id
        raise KeyTaken, "source_key #{existing.source_key.inspect} already names a link on transaction " \
                        "#{existing.cash_transaction_id}; delete that link first to move it"
      end

      Result.new(link: existing, created: false)
    end
    private_class_method :replayed

    # Strings trimmed; the optional ones are nil when blank, so a blank
    # source_key never takes part in idempotency.
    sig { params(attributes: T.untyped).returns(T::Hash[Symbol, T.nilable(String)]) }
    def self.normalize(attributes)
      ATTRIBUTES.to_h do |name|
        value = attributes[name]
        [ name, value.nil? ? nil : value.to_s.strip.presence ]
      end
    end
    private_class_method :normalize

    sig { params(link: TransactionLink, transaction: CashTransaction, by: T.nilable(User)).void }
    def self.record(link, transaction, by)
      Activity.record(
        source: "transaction_link", event: "link.added", subject: transaction,
        household_id: transaction.household_id,
        summary: "#{TransactionLinks.actor(link.source_app, by)} linked #{TransactionLinks.describe(transaction)} " \
                 "to #{link.app}: #{link.label}",
        payload: TransactionLinks.payload(link)
      )
    end
    private_class_method :record
  end
end
