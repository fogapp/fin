# typed: strict

module Plaid
  # Removes the copies InvestmentTransactionSync used to make when Plaid
  # re-issued a row's id (see InvestmentFingerprint).
  #
  # It asks Plaid for the item's whole two-year window and, per fingerprint,
  # compares how many rows Plaid reports with how many the ledger holds. Only
  # the surplus goes, and only for fingerprints Plaid does report — so a row
  # Plaid knows nothing about (imported from a file, entered by hand, older
  # than the window) is never touched. Of the rows sharing a fingerprint, the
  # ones Plaid still reports by id are kept first, then the oldest.
  #
  # A failed or partial fetch raises before anything is removed.
  class PruneReissuedInvestmentTransactions
    extend T::Sig

    WINDOW = T.let(2.years, ActiveSupport::Duration)

    # repeats: content Plaid itself reports more than once, under separate
    # ids, as [candidates, ledger rows held]. Those rows stay — the prune
    # never goes below Plaid's own count — and are listed so they can be
    # judged by eye: two real identical transactions, or Plaid doubling up.
    # doubled: the account-months Plaid reports twice over (DoubledFeed),
    # where its count was halved.
    #
    # dropped: copies of rows Plaid has stopped reporting as they stand (it
    # re-issued them a dozen times, then retyped or withdrew them). With
    # nothing to count against, one of each is kept — and only where the
    # copies came from Plaid on separate occasions, the mark of a re-import;
    # identical rows that arrived together are left alone. Part of surplus.
    Result = Struct.new(:plaid_rows, :surplus, :removed, :repeats, :doubled, :dropped, keyword_init: true)

    # Rows written by one sync land within this of each other.
    SAME_RUN = T.let(1.hour, ActiveSupport::Duration)

    sig { params(plaid_item: ::PlaidItem, dry_run: T::Boolean).void }
    def initialize(plaid_item, dry_run: true)
      @plaid_item = plaid_item
      @dry_run    = dry_run
    end

    sig { returns(Result) }
    def call
      found   = fetch
      held    = held_rows(found)
      verdict = DoubledFeed.judge(found)
      dropped = dropped_copies(found, held, verdict.counts)
      surplus = surplus_rows(found, held, verdict.counts) + dropped
      removed = 0

      unless @dry_run
        # Not a household event: nothing was sold, bought or paid.
        ::Workflows::Events.suppress do
          surplus.each do |row|
            row.destroy!
            removed += 1
          end
        end
      end

      # Still repeated after allowing for a doubled feed: Plaid's own count
      # stands for these.
      repeats = found.group_by(&:fingerprint).select { |fingerprint, _| verdict.counts.fetch(fingerprint) > 1 }
                     .map { |fingerprint, group| [ group, held.fetch(fingerprint, []).size ] }
      Result.new(plaid_rows: found.size, surplus: surplus, removed: removed, repeats: repeats, doubled: verdict.doubled,
                 dropped: dropped)
    end

    private

    sig { returns(T::Array[InvestmentTransactionSync::Candidate]) }
    def fetch
      context = SyncContext.new(plaid_item: @plaid_item, client: ::PlaidClient.new, only_account: nil, first_sync: false)
      sync_result = ::PlaidSyncer::Result.new(added: 0, modified: 0, removed: 0, errors: [], sub_errors: [])
      InvestmentTransactionSync.new(context).candidates(sync_result, start_date: WINDOW.ago.to_date, strict: true)
    end

    sig do
      params(found: T::Array[InvestmentTransactionSync::Candidate],
             held: T::Hash[InvestmentFingerprint::Key, T::Array[::InvestmentTransaction]],
             counts: T::Hash[InvestmentFingerprint::Key, Integer])
        .returns(T::Array[::InvestmentTransaction])
    end
    def dropped_copies(found, held, counts)
      reported_ids = found.map { |c| c.txn.investment_transaction_id }.to_set

      held.flat_map do |fingerprint, rows|
        next [] if counts.key?(fingerprint) || rows.size < 2
        next [] unless rows.all? { |row| row[:origin] == ::LedgerOrigin::PLAID }

        oldest_first = rows.sort_by { |row| [ row.created_at, row.id ] }
        next [] if T.must(oldest_first.last).created_at - T.must(oldest_first.first).created_at <= SAME_RUN

        # Plaid may still report one of the ids with other content (it
        # retyped the row after re-issuing it): that row is the live one.
        # Otherwise the oldest stands for the transaction.
        live = rows.select { |row| reported_ids.include?(row.source_row_hash) }
        rows - (live.presence || oldest_first.first(1))
      end
    end

    sig do
      params(found: T::Array[InvestmentTransactionSync::Candidate])
        .returns(T::Hash[InvestmentFingerprint::Key, T::Array[::InvestmentTransaction]])
    end
    def held_rows(found)
      return {} if found.empty?

      InvestmentFingerprint.rows_by_key(account_ids: found.map { |c| c.account.id }.uniq,
                                        dates:       found.map { |c| c.txn.date.to_date }.uniq)
    end

    sig do
      params(found: T::Array[InvestmentTransactionSync::Candidate],
             held: T::Hash[InvestmentFingerprint::Key, T::Array[::InvestmentTransaction]],
             counts: T::Hash[InvestmentFingerprint::Key, Integer])
        .returns(T::Array[::InvestmentTransaction])
    end
    def surplus_rows(found, held, counts)
      reported_ids = found.map { |c| c.txn.investment_transaction_id }.to_set

      counts.flat_map do |fingerprint, count|
        rows = held.fetch(fingerprint, [])
        next [] if rows.size <= count

        keep_first = rows.sort_by { |row| [ reported_ids.include?(row.source_row_hash) ? 0 : 1, row.created_at, row.id ] }
        keep_first.drop(count)
      end
    end
  end
end
