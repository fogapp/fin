require "rails_helper"
require "stringio"

# The guarantees an import makes beyond "the same file twice adds nothing":
# a reshaped export adds nothing, an overlapping one adds only what is new,
# and a file never doubles what a bank connection supplies.
RSpec.describe "Import idempotency" do
  let(:account) { create(:account) }

  def card_file(rows, header: "Transaction Date,Post Date,Description,Category,Type,Amount,Memo")
    StringIO.new(([ header ] + rows).join("\n"))
  end

  def card_row(date: "01/15/2025", desc: "STARBUCKS #1234", amount: "-5.75", extra: nil)
    [ date, date, desc, "Coffee Shops", "Sale", amount, "", extra ].compact.join(",")
  end

  def import_card(rows, **file_options)
    record = create(:csv_import)
    result = Importers::CreditCardCsv.new(source: card_file(rows, **file_options), csv_import: record, account: account).call
    [ result, record.reload ]
  end

  describe "a bank reshaping its export" do
    it "adds nothing when the same transactions arrive with an extra column" do
      import_card([ card_row, card_row(desc: "NETFLIX", amount: "-15.99") ])

      result, record = import_card([ card_row(extra: "1234"), card_row(desc: "NETFLIX", amount: "-15.99", extra: "1234") ],
                                   header: "Transaction Date,Post Date,Description,Category,Type,Amount,Memo,Card")

      expect(result.imported).to eq(0)
      expect(result.skipped).to eq(2)
      expect(CashTransaction.count).to eq(2)
      expect(record.notes).to eq("2 rows skipped: already in the account with the same date, amount and description")
    end

    it "adds nothing when only case and spacing changed" do
      import_card([ card_row(desc: "Zelle payment to Susana  Catala 29585077922") ])

      result, = import_card([ card_row(desc: "ZELLE PAYMENT TO SUSANA CATALA 29585077922") ])

      expect(result.imported).to eq(0)
      expect(CashTransaction.count).to eq(1)
    end

    it "keeps two identical purchases, however often and in whatever shape they are re-imported" do
      import_card([ card_row, card_row ])
      import_card([ card_row, card_row ])
      import_card([ card_row(extra: "1234"), card_row(extra: "1234") ],
                  header: "Transaction Date,Post Date,Description,Category,Type,Amount,Memo,Card")

      expect(CashTransaction.count).to eq(2)
    end
  end

  describe "overlapping exports" do
    it "adds only the purchase the later export gained" do
      import_card([ card_row ])

      result, = import_card([ card_row(extra: "1234"), card_row(extra: "1234"), card_row(date: "01/16/2025", extra: "1234") ],
                            header: "Transaction Date,Post Date,Description,Category,Type,Amount,Memo,Card")

      expect(result.imported).to eq(2)
      expect(result.skipped).to eq(1)
      expect(CashTransaction.where(transaction_date: Date.new(2025, 1, 15)).count).to eq(2)
    end

    it "does not treat the same content in another account as held" do
      create(:cash_transaction, account: create(:account), transaction_date: Date.new(2025, 1, 15), amount: -5.75,
             description: "STARBUCKS #1234")

      result, = import_card([ card_row ])

      expect(result.imported).to eq(1)
    end
  end

  describe "an account a bank connection feeds" do
    def plaid_row(date)
      create(:cash_transaction, account: account, transaction_date: date, post_date: date, amount: -9.99,
             description: "Plaid wording", origin: LedgerOrigin::PLAID)
    end

    it "imports only the history before the connection's first transaction" do
      create(:plaid_account, account: account)
      plaid_row(Date.new(2025, 1, 10))
      plaid_row(Date.new(2025, 1, 20))

      result, record = import_card([ card_row(date: "01/05/2025"), card_row(date: "01/10/2025"), card_row(date: "03/01/2025") ])

      expect(result.imported).to eq(1)
      expect(result.skipped).to eq(2)
      expect(CashTransaction.where(origin: LedgerOrigin::FILE).pluck(:transaction_date)).to eq([ Date.new(2025, 1, 5) ])
      expect(record.notes).to eq("2 rows skipped: from 2025-01-10 on, which the bank connection already supplies for #{account.name}")
    end

    # Plaid's history starts at a posted date but includes charges authorized
    # before it. Days it only partly delivers are still the file's.
    it "measures coverage on the posted date, not the authorized one" do
      create(:plaid_account, account: account)
      create(:cash_transaction, account: account, transaction_date: Date.new(2025, 5, 29), post_date: Date.new(2025, 6, 1),
             amount: -9.99, origin: LedgerOrigin::PLAID)
      row = ->(txn, post) { [ txn, post, "STARBUCKS #1234", "Coffee Shops", "Sale", "-5.75", "" ].join(",") }

      result, = import_card([ row.("05/30/2025", "05/31/2025"), row.("05/30/2025", "06/02/2025") ])

      expect(result.imported).to eq(1)
      expect(CashTransaction.where(origin: LedgerOrigin::FILE).sole.post_date).to eq(Date.new(2025, 5, 31))
    end

    it "takes over again after the connection's last transaction once the link is gone" do
      plaid_row(Date.new(2025, 1, 10))
      plaid_row(Date.new(2025, 1, 20))

      result, = import_card([ card_row(date: "01/15/2025"), card_row(date: "03/01/2025") ])

      expect(result.imported).to eq(1)
      expect(CashTransaction.where(origin: LedgerOrigin::FILE).pluck(:transaction_date)).to eq([ Date.new(2025, 3, 1) ])
    end

    it "imports freely into an account no connection has fed" do
      create(:cash_transaction, account: account, transaction_date: Date.new(2025, 1, 10), amount: -9.99)

      result, = import_card([ card_row(date: "01/15/2025") ])

      expect(result.imported).to eq(1)
    end
  end

  describe "a broker export" do
    let(:brokerage) { create(:account, account_number: "****4321") }

    def import_schwab
      record = create(:csv_import)
      result = Importers::BrokerExportCsv.new(source: Rails.root.join("spec/fixtures/broker_exports/schwab.csv").to_s,
                                              preset: Importers::Presets.find("schwab"), csv_import: record,
                                              target_account: brokerage).call
      [ result, record.reload ]
    end

    it "adds nothing when its rows are already held under other row hashes" do
      first, = import_schwab
      InvestmentTransaction.find_each { |t| t.update_columns(source_row_hash: "reshaped-#{t.id}") }

      second, record = import_schwab

      expect(second.imported).to eq(0)
      expect(second.skipped).to eq(first.imported)
      expect(record.notes).to include("already in the account with the same date, amount and description")
    end

    it "stays out of what a brokerage connection supplies, and still brings what it never does" do
      create(:plaid_account, account: brokerage)
      create(:investment_transaction, account: brokerage, trade_date: Date.new(2000, 1, 1), origin: LedgerOrigin::PLAID)
      supplied = Plaid::InvestmentTransactionSync::TT_CATEGORIES.values

      result, record = import_schwab

      expect(record.notes).to include("which the bank connection already supplies for #{brokerage.name}")
      imported = InvestmentTransaction.where(origin: LedgerOrigin::FILE).joins(:transaction_type).pluck("transaction_types.category")
      expect(result.imported).to eq(imported.size)
      # Transfers and cash movements: Plaid's sync drops them, so the file is their only way in.
      expect(imported).not_to be_empty
      expect(imported & supplied).to be_empty
    end
  end

  it "labels what it imports as coming from a file" do
    import_card([ card_row ])

    expect(CashTransaction.sole.origin).to eq(LedgerOrigin::FILE)
  end
end
