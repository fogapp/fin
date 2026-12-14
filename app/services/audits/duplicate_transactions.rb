# typed: strict

module Audits
  # The backstop behind every ingestion path's own deduplication: looks in
  # both ledgers for the same transaction held more than once.
  #
  # Each feed deduplicates on what it trusts — a provider's id, a file row's
  # hash — and the database enforces only that key. When the key turns out to
  # be unstable (Plaid re-issued JPMorgan's investment ids for three months in
  # 2026 and each sync imported the rows again), nothing else notices. This
  # audit does, the morning after.
  #
  # The signature of a re-import is content that repeats *and* arrived on
  # separate occasions. Two identical purchases on one day are real, and
  # reach the ledger together in one sync or one file; the same row turning
  # up again hours or days later is the feed repeating itself. So a group is
  # reported when its rows share account, date, type, amount, quantity and
  # wording, and were created more than SAME_RUN apart.
  #
  # One issue per account and ledger, keyed by the exact set of rows, so a
  # dismissed report stays dismissed until the set changes.
  class DuplicateTransactions
    extend T::Sig

    # Rows written by one sync or one import land within this of each other.
    SAME_RUN = "1 hour"
    LOOKBACK = T.let(2.years, ActiveSupport::Duration)
    LISTED   = 10

    WORDING = "LOWER(REGEXP_REPLACE(BTRIM(COALESCE(description, '')), '\\s+', ' ', 'g'))"
    REPEATED = "COUNT(*) > 1 AND MAX(created_at) - MIN(created_at) > INTERVAL '#{SAME_RUN}'"

    COUNT = T.let(Arel.sql("COUNT(*)"), T.untyped)
    IDS   = T.let(Arel.sql("STRING_AGG(id::text, ',' ORDER BY id::text)"), T.untyped)

    Group = Struct.new(:account_id, :date, :description, :amount, :count, :ids, keyword_init: true)

    sig { void }
    def call
      report("cash", "transaction", cash_groups)
      report("investment", "investment transaction", investment_groups)
    end

    private

    sig { returns(T::Array[Group]) }
    def cash_groups
      rows = CashTransaction
        .where(transaction_date: LOOKBACK.ago.to_date..)
        .group(:account_id, :transaction_date, :amount, Arel.sql(WORDING))
        .having(REPEATED)
        .pluck(:account_id, :transaction_date, Arel.sql("MIN(description)"), :amount, COUNT, IDS)
      groups(rows)
    end

    # The security is left out: it is one of the things Plaid changes when it
    # re-issues a row (Plaid::InvestmentFingerprint).
    sig { returns(T::Array[Group]) }
    def investment_groups
      rows = InvestmentTransaction
        .where(trade_date: LOOKBACK.ago.to_date..)
        .group(:account_id, :trade_date, :transaction_type_id, :amount_usd, :quantity, Arel.sql(WORDING))
        .having(REPEATED)
        .pluck(:account_id, :trade_date, Arel.sql("MIN(description)"), :amount_usd, COUNT, IDS)
      groups(rows)
    end

    sig { params(rows: T::Array[T.untyped]).returns(T::Array[Group]) }
    def groups(rows)
      rows.map do |account_id, date, description, amount, count, ids|
        Group.new(account_id: account_id, date: date, description: description, amount: amount, count: count, ids: ids)
      end
    end

    sig { params(ledger: String, noun: String, found: T::Array[Group]).void }
    def report(ledger, noun, found)
      by_account = found.group_by(&:account_id)
      names = Account.where(id: by_account.keys.compact).pluck(:id, :name).to_h
      current = by_account.map do |account_id, account_groups|
        key = issue_key(ledger, account_id, account_groups)
        # An issue that exists under this key — open or dismissed — is this
        # same set of rows, already reported.
        raise_issue(key, names[account_id] || "No account", noun, account_groups) unless Issue.exists?(key: key)
        key
      end

      # Whatever was reported before and is no longer true: rows removed, or
      # the set changed (and was reported afresh above).
      Issue.active.where("key LIKE ?", "#{Issue.sanitize_sql_like("duplicate_transactions:#{ledger}:")}%")
           .where.not(key: current).update_all(dismissed_at: Time.current)
    end

    sig { params(ledger: String, account_id: T.nilable(String), found: T::Array[Group]).returns(String) }
    def issue_key(ledger, account_id, found)
      digest = Digest::SHA256.hexdigest(found.map(&:ids).sort.join("|")).first(16)
      "duplicate_transactions:#{ledger}:#{account_id || 'none'}:#{digest}"
    end

    sig { params(key: String, account: String, noun: String, found: T::Array[Group]).void }
    def raise_issue(key, account, noun, found)
      surplus = found.sum { |g| g.count - 1 }
      listed = found.sort_by { |g| [ -(g.count - 1) * g.amount.to_d.abs, g.date ] }.first(LISTED).map do |g|
        "#{g.date} · #{format('%.2f', g.amount.to_d)} · #{g.description.to_s.truncate(70)} × #{g.count}"
      end

      Issue.raise_once!(
        key:      key,
        title:    "#{account}: #{surplus} #{noun}#{surplus == 1 ? '' : 's'} may be counted twice",
        body:     "These rows repeat a transaction the account already held, and arrived on a separate sync or " \
                  "import, which is what a feed repeating itself looks like. Two real, identical transactions " \
                  "on one day arrive together and are not listed. Check them, delete the copies, and dismiss " \
                  "this if they are genuine.\n\n#{listed.join("\n")}" \
                  "#{found.size > LISTED ? "\n(+#{found.size - LISTED} more)" : ''}",
        severity: Severity::Error,
        source:   "system_audit"
      )
    end
  end
end
