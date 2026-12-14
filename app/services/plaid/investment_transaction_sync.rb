# typed: strict

module Plaid
  # The investment-transaction domain of a Plaid sync: pages the date-window
  # /investments/transactions API and ingests trades/income rows. Unmappable
  # type/subtype pairs are tallied in #skipped_types for the coordinator's
  # activity warning. Failures land in result.sub_errors (never blocking the
  # transactions cursor).
  class InvestmentTransactionSync
    extend T::Sig

    # Subtype takes priority — Plaid often sends income as fee/interest or fee/dividend.
    PLAID_SUBTYPE_MAP = T.let({
      "dividend"                => "DIV",
      "qualified dividend"      => "DIV",
      "non-qualified dividend"  => "DIV",
      "interest"                => "INT",
      "buy"                     => "BUY",
      "sell"                    => "SELL",
      # A fund's capital gain distribution, paid in cash. It is income, not
      # a disposal: filed as a SELL it was relieved from the holding's cost
      # basis and counted as sale proceeds.
      "short-term capital gain" => "CGDIST",
      "long-term capital gain"  => "CGDIST"
    }.freeze, T::Hash[String, String])

    # Fallback when subtype doesn't match — only for unambiguous top-level types.
    PLAID_TYPE_MAP = T.let({
      "buy"  => "BUY",
      "sell" => "SELL",
      "fee"  => "FEE"
    }.freeze, T::Hash[String, String])

    TT_CATEGORIES = T.let({
      "BUY" => ::TransactionType::Category::PURCHASE, "SELL" => ::TransactionType::Category::SALE,
      "DIV" => ::TransactionType::Category::DIVIDEND, "INT" => ::TransactionType::Category::INTEREST,
      "FEE" => ::TransactionType::Category::FEES,
      # Income like a dividend (1099-DIV reports both), under its own code so
      # the two can still be told apart.
      "CGDIST" => ::TransactionType::Category::DIVIDEND
    }.freeze, T::Hash[String, String])

    TT_DESCRIPTIONS = T.let({ "CGDIST" => "Capital gain distribution" }.freeze, T::Hash[String, String])

    sig { returns(T::Hash[String, Integer]) }
    attr_reader :skipped_types

    # NOTE: the start window reads plaid_item.last_synced_at at construction
    # time — the coordinator must build this service BEFORE stamping a new
    # last_synced_at for the current run.
    sig { params(context: SyncContext).void }
    def initialize(context)
      @context       = context
      @skipped_types = T.let(Hash.new(0), T::Hash[String, Integer])

      # Plaid investments is a date-window API and transactions post with a
      # 1-3 day lag; a window starting at last_synced_at loses them forever.
      # Re-query a trailing 30-day overlap (dedup makes it idempotent), and do
      # the full 2-year backfill whenever this item has no investment history
      # (covers first syncs that previously hit PRODUCT_NOT_READY).
      plaid_item = context.plaid_item
      has_history = ::InvestmentTransaction
        .where(account_id: plaid_item.plaid_accounts.select(:account_id))
        .exists?
      @start_date = T.let(
        if has_history && plaid_item.last_synced_at
          [ T.must(plaid_item.last_synced_at).to_date - 30, 2.years.ago.to_date ].max
        else
          2.years.ago.to_date
        end, Date
      )
    end

    # One fetched row that would be imported: mapped to a transaction type and
    # a linked account, with the fingerprint that identifies it when Plaid
    # re-issues its id.
    class IncompleteWindow < StandardError; end

    Candidate = Struct.new(:txn, :account, :security, :code, :fingerprint, keyword_init: true)

    sig { params(result: ::PlaidSyncer::Result).void }
    def call(result)
      import(candidates(result), result)
    rescue ::Plaid::ApiError => e
      # Skip gracefully if the product isn't available, user hasn't consented, or we're rate-limited
      raise unless ErrorInfo.from(e).skippable_product_error?
    end

    # Every importable row Plaid reports from start_date to today, across all
    # pages. Raises Plaid::ApiError as-is. A row that can't be read is
    # recorded and passed over, so one bad row doesn't stop a sync — unless
    # `strict`, for a caller that acts on the *absence* of a row and must
    # never work from a partial window.
    sig { params(result: ::PlaidSyncer::Result, start_date: Date, strict: T::Boolean).returns(T::Array[Candidate]) }
    def candidates(result, start_date: @start_date, strict: false)
      end_date = Date.current
      offset   = 0
      total    = T.let(0, T.untyped)
      found    = T.let([], T::Array[Candidate])

      loop do
        response = fetch_page(start_date, end_date, offset, patient: strict)

        securities_map = @context.build_securities_map(response.securities, result)

        response.investment_transactions.each do |txn|
          next if @context.skip_account?(txn.account_id)

          candidate = candidate_for(txn, securities_map)
          found << candidate if candidate
        rescue => e
          raise if strict

          result.sub_errors << { scope: "investment_transaction", transaction_id: txn.investment_transaction_id, error: e.message }
          Rails.logger.warn("[PlaidSyncer] investment txn #{txn.investment_transaction_id} failed: #{e.message}")
        end

        offset += response.investment_transactions.size
        total = response.total_investment_transactions.to_i
        break if response.investment_transactions.empty? || offset >= total
      end

      # Paging by offset over a list that can change underneath it: a short
      # read is survivable for a sync (the next one overlaps), never for a
      # caller that deletes what Plaid no longer reports.
      raise IncompleteWindow, "Plaid reported #{total} investment transactions but returned #{offset}" if strict && offset != total

      # A row that moved between pages while they were being read comes back
      # twice. It is one transaction, and must count as one.
      found.uniq { |candidate| candidate.txn.investment_transaction_id }
    end

    private

    # Plaid limits investments calls per item per minute. A sync that hits
    # the limit gives up until its next run; a `patient` caller, which needs
    # the whole window in one go, waits the minute out and asks again.
    RATE_LIMIT_WAIT    = 65 # seconds
    RATE_LIMIT_RETRIES = 4

    sig { params(start_date: Date, end_date: Date, offset: Integer, patient: T::Boolean).returns(T.untyped) }
    def fetch_page(start_date, end_date, offset, patient:)
      waited = 0
      begin
        @context.client.get_investment_transactions(@context.plaid_item.access_token,
                                                    start_date: start_date, end_date: end_date, offset: offset)
      rescue ::Plaid::ApiError => e
        raise unless patient && ErrorInfo.from(e).type == ErrorInfo::RATE_LIMIT_TYPE && waited < RATE_LIMIT_RETRIES

        waited += 1
        Rails.logger.info("[PlaidSyncer] investments rate limit at offset #{offset}; waiting #{RATE_LIMIT_WAIT}s (#{waited}/#{RATE_LIMIT_RETRIES})")
        sleep(RATE_LIMIT_WAIT)
        retry
      end
    end

    sig { params(txn: T.untyped, securities_map: T::Hash[String, T.nilable(::Security)]).returns(T.nilable(Candidate)) }
    def candidate_for(txn, securities_map)
      plaid_account = @context.plaid_account_for(txn.account_id)
      return nil unless plaid_account&.linked?

      # Crypto wallets render every on-chain transfer as a zero-amount "fee"
      # row (quantity = token amount, amount/price/fees all 0), including
      # airdrop spam. No financial content — skip rather than import.
      return nil if txn.type.to_s == "fee" && txn.amount.to_f.zero? && txn.fees.to_f.zero?

      tt_code = PLAID_SUBTYPE_MAP[txn.subtype.to_s] || PLAID_TYPE_MAP[txn.type.to_s]
      unless tt_code
        # Tally instead of silently dropping — surfaced as an activity warning
        # at the end of the sync.
        key = "#{txn.type}/#{txn.subtype}"
        @skipped_types[key] = @skipped_types[key].to_i + 1
        return nil
      end

      account = T.must(plaid_account.account)
      Candidate.new(
        txn: txn, account: account, code: tt_code,
        security:    txn.security_id ? securities_map[txn.security_id] : nil,
        fingerprint: InvestmentFingerprint.of_plaid(txn, account_id: account.id, code: tt_code)
      )
    end

    # A row is new only when its id is unknown *and* the ledger holds fewer
    # rows with its fingerprint than Plaid reports. The id check alone
    # re-imported every row whose id Plaid re-issued (see
    # InvestmentFingerprint); the count keeps two genuinely identical
    # transactions on one day as two rows.
    sig { params(found: T::Array[Candidate], result: ::PlaidSyncer::Result).void }
    def import(found, result)
      return if found.empty?

      known_ids = ::InvestmentTransaction
        .where(source_row_hash: found.map { |c| c.txn.investment_transaction_id })
        .pluck(:source_row_hash).to_set
      held = InvestmentFingerprint.rows_by_key(account_ids: found.map { |c| c.account.id }.uniq,
                                               dates:       found.map { |c| c.txn.date.to_date }.uniq)
      reissued = 0
      # Plaid's count, corrected where it reports an account twice over.
      verdict = DoubledFeed.judge(found)
      report_doubled(verdict.doubled)

      found.group_by(&:fingerprint).each do |fingerprint, group|
        fresh = group.reject { |c| known_ids.include?(c.txn.investment_transaction_id) }
        room  = [ verdict.counts.fetch(fingerprint) - held.fetch(fingerprint, []).size, 0 ].max
        reissued += [ fresh.size - room, 0 ].max

        fresh.first(room).each do |candidate|
          create_transaction(candidate)
        rescue => e
          id = candidate.txn.investment_transaction_id
          result.sub_errors << { scope: "investment_transaction", transaction_id: id, error: e.message }
          Rails.logger.warn("[PlaidSyncer] investment txn #{id} failed: #{e.message}")
        end
      end

      return if reissued.zero?

      Rails.logger.info("[PlaidSyncer] item=#{@context.plaid_item.id} skipped #{reissued} investment " \
                        "transactions already in the ledger under an earlier Plaid id")
    end

    # Says so where the household will see it: the ledger is right, but the
    # feed is not, and only the institution or Plaid can mend that.
    sig { params(doubled: T::Array[DoubledFeed::Stretch]).void }
    def report_doubled(doubled)
      doubled.map(&:account).uniq.each do |account|
        # Once: a dismissed notice stays dismissed.
        next if ::Issue.exists?(key: "plaid_doubled_feed:#{account.id}")

        ::Issue.raise_once!(
          key:      "plaid_doubled_feed:#{account.id}",
          title:    "Plaid reports #{account.name}'s investment transactions twice",
          body:     "Every recent transaction in #{account.name} arrives from Plaid as two identical rows under " \
                    "different ids. Fin books each once. Nothing needs doing unless the account's activity looks " \
                    "short; this notice is here so the cause is on record.",
          severity: ::Severity::Info,
          source:   "plaid_sync"
        )
      end
    end

    sig { params(candidate: Candidate).void }
    def create_transaction(candidate)
      txn = candidate.txn
      tt_code = candidate.code
      tt = ::TransactionType.find_or_create_by!(code: tt_code) do |t|
        t.category = TT_CATEGORIES[tt_code]
        t.code_description = TT_DESCRIPTIONS.fetch(tt_code, tt_code)
      end

      income = %w[Dividend Interest].include?(tt.category) ? txn.amount.to_f.abs : nil

      ::InvestmentTransaction.create!(
        account:          candidate.account,
        security:         candidate.security,
        transaction_type: tt,
        trade_date:       txn.date,
        quantity:         txn.quantity.to_f.abs,
        price_usd:        txn.price,
        amount_usd:       txn.amount.to_f.abs,
        income_usd:       income,
        commissions_usd:  txn.fees,
        description:      txn.name,
        source_row_hash:  txn.investment_transaction_id,
        origin:           ::LedgerOrigin::PLAID
      )
    end
  end
end
