# typed: strict

require "csv"
require "digest"

module Importers
  Result = Struct.new(:imported, :skipped, :errors, keyword_init: true)

  # Shared scaffolding for the CSV importers: the CsvImport status lifecycle,
  # BOM-safe row enumeration, date/decimal parsing, error formatting, and
  # the three checks that keep an import from adding a transaction the ledger
  # already holds:
  #
  #   1. source_row_hash — this exact row of this file was imported before
  #      (#dedup_row_hash, #already_imported?).
  #   2. content — the ledger already holds as many rows with this account,
  #      date, amount and wording as the file has shown so far
  #      (#ledger_holds?). This is what survives a bank adding a column or
  #      reformatting a cell, either of which changes every row hash.
  #   3. coverage — the account is fed by a bank connection, which is the
  #      authority for the dates it supplies (#connection_covers?). The same
  #      transaction arrives from the two feeds with different wording, so no
  #      content check can pair them.
  #
  # Each skip is counted and its reason recorded in the import's notes. Including classes implement `import_row!(row, result)`
  # and may implement `prepare!` for per-file setup that should fail the
  # import as a whole (e.g. resolving the target account).
  module RowImport
    extend T::Sig

    extend T::Helpers

    # Mixed into T::Struct importers, so Kernel helpers (respond_to?, raise,
    # BigDecimal) resolve through the includer. The includer also supplies
    # csv_import/source (T::Struct props), import_row!, and optionally
    # prepare!; those come in as untyped via `T.bind(self, T.untyped)` in the
    # methods that call them, since T::Struct props can't carry `override.`.
    requires_ancestor { Kernel }

    BOM = T.let("\xEF\xBB\xBF".b, String)

    sig { returns(T.untyped) }
    def call
      T.bind(self, T.untyped) # csv_import/source/import_row!/prepare! come from the includer
      result = Result.new(imported: 0, skipped: 0, errors: [])

      csv_import&.update!(status: :processing, started_at: Time.current,
                          imported_count: 0, skipped_count: 0, error_count: 0,
                          error_log: nil, notes: nil)

      begin
        prepare! if respond_to?(:prepare!, true)
        each_row do |row|
          csv_row = T.cast(row, CSV::Row)
          next if csv_row.to_h.values.all?(&:blank?)
          import_row!(csv_row, result)
        rescue => e
          result.errors << { row: row.to_h, error: e.message }
        end
      rescue => e
        csv_import&.update!(status: :failed, finished_at: Time.current,
                            error_log: "Fatal: #{e.class}: #{e.message}")
        if csv_import
          Activity.record(
            source: "import", event: "import.failed", severity: Severity::Error,
            summary: "CSV import #{csv_import.source_filename} failed: #{e.class}: #{e.message}",
            subject: csv_import
          )
        end
        raise
      end

      csv_import&.update!(
        status: :completed,
        finished_at: Time.current,
        imported_count: result.imported,
        skipped_count: result.skipped,
        error_count: result.errors.size,
        error_log: format_errors(result.errors),
        notes: format_skips
      )

      if csv_import
        Workflows::Events.publish("import.completed", subject: csv_import,
                                  payload: { "kind" => csv_import.kind,
                                             "imported" => result.imported,
                                             "skipped" => result.skipped,
                                             "errors" => result.errors.size })
        Activity.record(
          source: "import", event: "import.completed",
          severity: result.errors.any? ? Severity::Warning : Severity::Info,
          summary: "CSV import #{csv_import.source_filename} (#{csv_import.kind}): " \
                   "#{result.imported} imported, #{result.skipped} skipped" \
                   "#{result.errors.any? ? ", #{result.errors.size} errors" : ''}",
          subject: csv_import,
          payload: { kind: csv_import.kind, imported: result.imported,
                     skipped: result.skipped, errors: result.errors.size }
        )
      end

      result
    end

    private

    sig { params(block: T.proc.params(arg0: T.any(CSV::Row, T::Array[T.untyped])).void).void }
    def each_row(&block)
      T.bind(self, T.untyped) # `source` is supplied by the includer
      if source.respond_to?(:read)
        source.rewind if source.respond_to?(:rewind)
        data = source.read.dup
        data.force_encoding("ASCII-8BIT")
        data.sub!(/\A#{Regexp.escape(BOM)}/, "")
        data.force_encoding("UTF-8")
        CSV.parse(data, headers: true, &block)
      else
        CSV.foreach(source, headers: true, encoding: "bom|utf-8", &block)
      end
    end

    # Accepts "04/19/2026" or "04/17/2026 11:59:59".
    sig { params(value: T.nilable(String)).returns(T.nilable(Date)) }
    def parse_date(value)
      return nil if value.blank?
      value = value.to_s.strip.split(" ").first
      Date.strptime(T.must(value), "%m/%d/%Y")
    rescue Date::Error
      Date.parse(T.must(value)) rescue nil
    end

    sig { params(value: T.untyped).returns(T.nilable(BigDecimal)) }
    def dec(value)
      return nil if value.nil? || value.to_s.strip.empty?
      BigDecimal(value.to_s.gsub(",", ""))
    rescue ArgumentError
      nil
    end

    # The historical content-only hash. Still checked for dedup so files
    # imported before the scoped hash existed aren't re-imported.
    sig { params(row: T.untyped, scope: T.untyped).returns(String) }
    def content_row_hash(row, scope: nil)
      Digest::SHA256.hexdigest([ scope, row.to_h.to_a.sort ].compact.to_s)
    end

    # Dedup hash: row content + import scope (e.g. target account id) + a
    # per-file occurrence counter. The scope lets identical data be imported
    # into two different accounts; the counter lets two legitimately
    # identical rows in one statement (same coffee, same day, same amount)
    # both import instead of the second being silently skipped.
    sig { params(row: T.untyped, scope: T.untyped).returns(String) }
    def dedup_row_hash(row, scope: nil)
      content = row.to_h.to_a.sort.to_s
      key = [ scope, content ]
      @row_occurrences = T.let(@row_occurrences, T.nilable(T::Hash[T.untyped, Integer]))
      @row_occurrences ||= Hash.new(0)
      occurrence = @row_occurrences[key]
      @row_occurrences[key] += 1
      Digest::SHA256.hexdigest([ scope, content, occurrence ].to_s)
    end

    sig { params(model: T.untyped, hash: String, row: T.untyped).returns(T::Boolean) }
    def already_imported?(model, hash, row)
      model.exists?(source_row_hash: hash) ||
        model.exists?(source_row_hash: Digest::SHA256.hexdigest(row.to_h.to_a.sort.to_s))
    end

    # Skips a row, remembering why for the import's notes.
    sig { params(result: T.untyped, reason: String).void }
    def skip!(result, reason)
      result.skipped += 1
      @skips = T.let(@skips, T.nilable(T::Hash[String, Integer]))
      @skips ||= Hash.new(0)
      @skips[reason] += 1
    end

    ALREADY_IMPORTED = "already imported from this file or an earlier one"
    ALREADY_HELD     = "already in the account with the same date, amount and description"

    # Whether the ledger already holds this row, by content rather than by
    # row hash. `key` is the row's canonical content (account, date, amount,
    # wording); the block counts the ledger rows that match it.
    #
    # The comparison is by count: the file's k-th row with some content is
    # new only when the ledger held fewer than k such rows before this import
    # touched them. Two identical purchases on one day both import, an
    # overlapping statement adds nothing, and a later export that has gained
    # a second identical purchase adds exactly that one. Call it for every
    # row, skipped or not, so the count follows the file.
    sig { params(key: T::Array[T.untyped], held: T.proc.returns(Integer)).returns(T::Boolean) }
    def ledger_holds?(key, &held)
      @content_seen = T.let(@content_seen, T.nilable(T::Hash[T.untyped, Integer]))
      @content_held = T.let(@content_held, T.nilable(T::Hash[T.untyped, Integer]))
      @content_seen ||= Hash.new(0)
      @content_held ||= {}
      @content_seen[key] += 1
      # Read once, at first sight: before this import has added any such row.
      @content_held[key] = held.call unless @content_held.key?(key)
      @content_seen.fetch(key) <= @content_held.fetch(key)
    end

    # Cash-ledger rows with this content, for #ledger_holds?.
    sig { params(account: T.untyped, date: T.nilable(Date), amount: T.untyped, description: T.untyped).returns(Integer) }
    def cash_rows_like(account, date, amount, description)
      return 0 if date.nil? || amount.nil?

      CashTransaction.where(account_id: account&.id, transaction_date: date, amount: amount)
                     .pluck(:description).count { |text| wording(text) == wording(description) }
    end

    # Investment-ledger rows with this content, for #ledger_holds?.
    sig { params(attributes: T::Hash[Symbol, T.untyped]).returns(Integer) }
    def investment_rows_like(attributes)
      return 0 if attributes[:trade_date].nil?

      InvestmentTransaction
        .where(attributes.slice(:account, :trade_date, :transaction_type, :security))
        .pluck(:quantity, :amount_usd, :amount_local, :description)
        .count { |row| investment_content(row) == investment_content(attributes.values_at(:quantity, :amount_usd, :amount_local, :description)) }
    end

    # The canonical content of an investment row, for #ledger_holds?.
    sig { params(attributes: T::Hash[Symbol, T.untyped]).returns(T::Array[T.untyped]) }
    def investment_key(attributes)
      [ attributes[:account]&.id, attributes[:trade_date], attributes[:transaction_type]&.id, attributes[:security]&.id,
        investment_content(attributes.values_at(:quantity, :amount_usd, :amount_local, :description)) ]
    end

    # Quantity, amounts and description, at the precision the ledger stores them.
    sig { params(values: T::Array[T.untyped]).returns(T::Array[T.untyped]) }
    def investment_content(values)
      quantity, amount_usd, amount_local, description = values
      [ quantity.to_d.round(8), amount_usd.to_d.round(4), amount_local.to_d.round(4), wording(description) ]
    end

    # Wording as compared between a file and the ledger: case and spacing
    # are the things banks change between exports.
    sig { params(text: T.untyped).returns(String) }
    def wording(text)
      text.to_s.squish.downcase
    end

    # The reason to skip a row because a bank connection supplies `account`
    # for its date, or nil when the file may add it.
    #
    # A connection covers from its earliest transaction in the account
    # onward while the account is linked, and only up to its latest once the
    # link is gone. Earlier history is the file's to fill.
    #
    # `date_sql` is the date the connection's own window runs on. For cash
    # that is the posted date: Plaid's history starts at a posted date but
    # reaches back to charges authorized before it, so measuring on the
    # transaction date would claim days Plaid only partly delivers.
    sig { params(model: T.untyped, date_sql: String, account: T.untyped, date: T.nilable(Date)).returns(T.nilable(String)) }
    def connection_covers?(model, date_sql, account, date)
      return nil if account.nil? || date.nil?

      @coverage = T.let(@coverage, T.nilable(T::Hash[String, T.untyped]))
      @coverage ||= {}
      unless @coverage.key?(account.id)
        fed = model.where(account_id: account.id, origin: LedgerOrigin::PLAID)
        first = fed.minimum(Arel.sql(date_sql))
        linked = PlaidAccount.where(account_id: account.id).exists?
        @coverage[account.id] = first ? (first..(linked ? Date::Infinity.new : fed.maximum(Arel.sql(date_sql)))) : nil
      end

      range = @coverage[account.id]
      return nil unless range&.cover?(date)

      "from #{range.begin.iso8601} on, which the bank connection already supplies for #{account.name}"
    end

    CASH_COVERAGE_DATE = "COALESCE(post_date, transaction_date)"

    # What the brokerage connection imports (Plaid::InvestmentTransactionSync
    # maps only these). Transfers, deposits and the rest it drops, so for
    # those the file is the only source and coverage does not apply.
    sig { params(account: T.untyped, attributes: T::Hash[Symbol, T.untyped]).returns(T.nilable(String)) }
    def brokerage_connection_covers?(account, attributes)
      category = attributes[:transaction_type]&.category
      return nil unless Plaid::InvestmentTransactionSync::TT_CATEGORIES.value?(category)

      connection_covers?(InvestmentTransaction, "trade_date", account, attributes[:trade_date])
    end

    sig { returns(T.nilable(String)) }
    def format_skips
      @skips = T.let(@skips, T.nilable(T::Hash[String, Integer]))
      return nil if @skips.blank?

      @skips.map { |reason, count| "#{count} #{count == 1 ? 'row' : 'rows'} skipped: #{reason}" }.join("\n")
    end

    sig { params(errors: T.untyped).returns(T.nilable(String)) }
    def format_errors(errors)
      return nil if errors.empty?
      errors.map { |e| "- #{e[:error]}" }.join("\n")
    end
  end
end
