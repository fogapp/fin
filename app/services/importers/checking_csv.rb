# typed: strict

module Importers
  class CheckingCsv < T::Struct
    include RowImport
    Result = Importers::Result

    const :source, T.untyped # rubocop:disable Sorbet/ForbidUntypedStructProps
    const :csv_import, T.untyped, default: nil # rubocop:disable Sorbet/ForbidUntypedStructProps
    const :account, T.untyped, default: nil # rubocop:disable Sorbet/ForbidUntypedStructProps

    private

    sig { params(row: CSV::Row, result: T.untyped).void }
    def import_row!(row, result)
      hash        = dedup_row_hash(row, scope: account&.id)
      description = row["Description"].presence
      date        = parse_date(row["Trade Date"])
      amount      = dec(row["Amount USD"])
      held        = ledger_holds?([ account&.id, date, amount, wording(description) ]) { cash_rows_like(account, date, amount, description) }

      return skip!(result, ALREADY_IMPORTED) if already_imported?(CashTransaction, hash, row)
      if (covered = connection_covers?(CashTransaction, CASH_COVERAGE_DATE, account, parse_date(row["Post Date"]) || date))
        return skip!(result, covered)
      end
      return skip!(result, ALREADY_HELD) if held

      # Payment legs skip merchant-rule categorization (see CreditCardCsv).
      match       = row["Type"].presence == "Payment" ? nil : Merchants::RuleMatcher.match_result(description)
      merchant    = match&.merchant
      category    = match&.category

      CashTransaction.create!(
        source:               "bank",
        transaction_date:     date,
        post_date:            parse_date(row["Post Date"]),
        description:          description,
        transaction_type:     row["Type"].presence,
        amount:               amount,
        balance:              dec(row["Balance"]),
        tran_code:            row["Tran Code"].presence,
        tran_code_description: row["Tran Code Description"].presence,
        account:              account,
        merchant:             merchant,
        category:             category,
        source_row_hash:      hash,
        origin:               LedgerOrigin::FILE
      )

      result.imported += 1
    end
  end
end
