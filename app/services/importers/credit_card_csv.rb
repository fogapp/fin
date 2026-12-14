# typed: strict

module Importers
  class CreditCardCsv < T::Struct
    include RowImport
    Result = Importers::Result

    const :source, T.untyped # rubocop:disable Sorbet/ForbidUntypedStructProps
    const :csv_import, T.untyped, default: nil # rubocop:disable Sorbet/ForbidUntypedStructProps
    const :account, T.untyped, default: nil # rubocop:disable Sorbet/ForbidUntypedStructProps

    private

    sig { params(row: CSV::Row, result: T.untyped).void }
    def import_row!(row, result)
      hash         = dedup_row_hash(row, scope: account&.id)
      description  = row["Description"].presence
      date         = parse_date(row["Transaction Date"])
      amount       = dec(row["Amount"])
      held         = ledger_holds?([ account&.id, date, amount, wording(description) ]) { cash_rows_like(account, date, amount, description) }

      return skip!(result, ALREADY_IMPORTED) if already_imported?(CashTransaction, hash, row)
      if (covered = connection_covers?(CashTransaction, CASH_COVERAGE_DATE, account, parse_date(row["Post Date"]) || date))
        return skip!(result, covered)
      end
      return skip!(result, ALREADY_HELD) if held

      raw_category = row["Category"].presence
      payment      = row["Type"].presence == "Payment"
      # Payment legs are money movement, not merchant activity — skip
      # merchant-rule categorization so payment descriptors can't be
      # miscategorized as spending.
      match        = payment ? nil : Merchants::RuleMatcher.match_result(description)
      merchant     = match&.merchant
      category     = match&.category || (payment ? nil : Category.find_by(name: raw_category))

      CashTransaction.create!(
        source:           "credit_card",
        transaction_date: date,
        post_date:        parse_date(row["Post Date"]),
        description:      description,
        raw_category:     raw_category,
        transaction_type: row["Type"].presence,
        amount:           amount,
        memo:             row["Memo"].presence,
        account:          account,
        merchant:         merchant,
        category:         category,
        source_row_hash:  hash,
        origin:           LedgerOrigin::FILE
      )

      result.imported += 1
    end
  end
end
