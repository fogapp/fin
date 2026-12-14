require "rails_helper"

# The broker presets end to end: each fixture is a synthetic file in its
# broker's real export layout (preamble and footer included), covering buys,
# sells, dividends, reinvestment, fees, transfers and an unusual row.
RSpec.describe Importers::BrokerExportCsv do
  let(:csv_import) { create(:csv_import) }

  def fixture(name) = Rails.root.join("spec/fixtures/broker_exports/#{name}.csv").to_s

  def import(name, preset: name, account: nil)
    described_class.new(source: fixture(name), preset: Importers::Presets.find(preset), csv_import: csv_import,
                        target_account: account).call
  end

  def txn(description_fragment)
    InvestmentTransaction.where("description ILIKE ?", "%#{description_fragment}%").sole
  end

  def category(txn) = txn.transaction_type.category

  shared_examples "an idempotent import" do |name, account_factory|
    it "imports nothing the second time" do
      account = account_factory && instance_exec(&account_factory)
      first = import(name, account: account)
      expect(first.errors).to be_empty
      expect(first.imported).to be_positive

      count = InvestmentTransaction.count
      second = import(name, account: account)
      expect(second.imported).to eq(0)
      expect(second.skipped).to eq(first.imported)
      expect(InvestmentTransaction.count).to eq(count)
    end
  end

  describe "Schwab" do
    let(:account) { create(:account, account_number: "****4321") }

    it "reads the title line's account, every action, and stops at the totals row" do
      result = import("schwab", account: account)

      expect(result.errors).to be_empty
      expect(result.imported).to eq(11)
      expect(InvestmentTransaction.pluck(:account_id).uniq).to eq([ account.id ])

      buy = InvestmentTransaction.find_by!(trade_date: Date.new(2026, 2, 12))
      expect(category(buy)).to eq("Purchase")
      expect([ buy.quantity, buy.price_usd, buy.amount_usd, buy.cost_usd ]).to eq([ 10, 285.4, 2854, 2854 ])
      expect(buy.security.ticker).to eq("VTI")

      sell = InvestmentTransaction.find_by!(trade_date: Date.new(2026, 3, 28))
      expect(category(sell)).to eq("Sale")
      expect([ sell.quantity, sell.amount_usd, sell.commissions_usd, sell.cost_usd ]).to eq([ 4, 1160.38, 0.02, nil ])

      interest = txn("BANK INT")
      expect([ category(interest), interest.income_usd, interest.trade_date ]).to eq([ "Interest", 3.17, Date.new(2026, 3, 15) ])

      reinvest = InvestmentTransaction.joins(:transaction_type).find_by!(transaction_types: { code: "REINVEST" })
      expect([ category(reinvest), reinvest.quantity, reinvest.cost_usd ]).to eq([ "Purchase", 0.4812, 13.45 ])
      expect(InvestmentTransaction.dividends.where(trade_date: Date.new(2026, 3, 10)).sole.income_usd).to eq(13.45)

      fee = InvestmentTransaction.joins(:transaction_type).find_by!(transaction_types: { code: "FEE" })
      expect([ fee.amount_usd, fee.security.ticker ]).to eq([ 1.25, "TSM" ])
      tax = InvestmentTransaction.joins(:transaction_type).find_by!(transaction_types: { code: "TAX" })
      expect([ tax.amount_usd, tax.tax_withheld ]).to eq([ 2.1, 2.1 ])

      out = InvestmentTransaction.joins(:transaction_type).find_by!(transaction_types: { code: "SEC-OUT" })
      expect([ category(out), out.quantity, out.security.ticker ]).to eq([ "Transfer Out", 3, "AAPL" ])

      # An expired put is recorded, never as a position in anything.
      option = InvestmentTransaction.joins(:transaction_type).find_by!(transaction_types: { code: "OPTION" })
      expect([ option.security, category(option) ]).to eq([ nil, "Option" ])

      deposit = InvestmentTransaction.joins(:transaction_type).find_by!(transaction_types: { code: "CASH-IN" })
      expect([ deposit.amount_usd, deposit.security ]).to eq([ 5000, nil ])
    end

    it "imports the current layout (no title line) into the account it was opened from" do
      csv = StringIO.new(<<~CSV)
        "Date","Action","Symbol","Description","Quantity","Price","Fees & Comm","Amount"
        "04/27/2026","Buy","BND","VANGUARD TOTAL BOND MARKET ETF","45","$73.7789","","-$3320.05"
      CSV
      result = described_class.new(source: csv, preset: Importers::Presets.find("schwab"), target_account: account).call

      expect(result.imported).to eq(1)
      expect(InvestmentTransaction.sole).to have_attributes(account_id: account.id, quantity: 45, cost_usd: 3320.05)
    end

    it "fails as a whole when no account is named and none was chosen" do
      csv = StringIO.new(%("Date","Action","Symbol","Description","Quantity","Price","Fees & Comm","Amount"\n) +
                         %("04/27/2026","Buy","BND","BOND ETF","1","$73","","-$73"\n))
      expect {
        described_class.new(source: csv, preset: Importers::Presets.find("schwab")).call
      }.to raise_error(described_class::ReadError, /doesn't say which account/)
    end

    include_examples "an idempotent import", "schwab", -> { account }
  end

  describe "Fidelity" do
    it "files each row under its own account, skipping the preamble and disclaimers" do
      individual = create(:account, account_number: "...6789", broker: create(:broker, name: "Fidelity"))
      result = import("fidelity", account: individual)

      expect(result.errors).to be_empty
      expect(result.imported).to eq(12)

      ira = Account.find_by!(account_number: "Z98765432")
      expect([ ira.name, ira.broker.name ]).to eq([ "Fidelity Rollover IRA …5432", "Fidelity" ])
      expect(InvestmentTransaction.where(account: ira).count).to eq(4)
      expect(InvestmentTransaction.where(account: individual).count).to eq(8)

      sell = txn("YOU SOLD")
      expect([ category(sell), sell.quantity, sell.amount_usd, sell.commissions_usd ]).to eq([ "Sale", 5, 1450.57, 0.03 ])
      expect(txn("YOU BOUGHT")).to have_attributes(quantity: 10, cost_usd: 2849, settlement_date: Date.new(2026, 2, 11))

      expect(category(txn("REINVESTMENT FIDELITY 500"))).to eq("Purchase")
      gain = txn("LONG-TERM CAP GAIN")
      expect([ gain.transaction_type.code, category(gain), gain.income_usd ]).to eq([ "CGDIST", "Dividend", 12.06 ])
      expect(txn("FOREIGN TAX PAID")).to have_attributes(amount_usd: 4.11, tax_withheld: 4.11)
      expect(txn("FEE CHARGED").amount_usd).to eq(15)

      transfer = txn("TRANSFERRED FROM")
      expect([ category(transfer), transfer.quantity, transfer.account ]).to eq([ "Transfer In", 12.5, ira ])

      # The core money market is Fidelity's cash, not a position.
      expect(category(txn("REINVESTMENT FIDELITY GOVERNMENT"))).to eq("Other")
      # A split's extra shares are recorded; the split itself moves quantities.
      expect(category(txn("DISTRIBUTION NVIDIA"))).to eq("Stock Split")
    end

    include_examples "an idempotent import", "fidelity", -> { create(:account, account_number: "Z23456789") }
  end

  describe "Vanguard" do
    it "reads the transactions section after the holdings, skipping sweeps" do
      result = import("vanguard")

      expect(result.errors).to be_empty
      expect(result.imported).to eq(9)
      main = Account.find_by!(account_number: "55501234")
      expect(main.broker.name).to eq("Vanguard")
      expect(Account.find_by!(account_number: "55507777").investment_transactions.sole.transaction_type.category)
        .to eq("Transfer In")

      expect(InvestmentTransaction.where(description: "Sweep in · VANGUARD FEDERAL MONEY MARKET FUND")).to be_empty
      buy = InvestmentTransaction.find_by!(trade_date: Date.new(2026, 2, 12))
      expect([ category(buy), buy.quantity, buy.cost_usd, buy.security.ticker ]).to eq([ "Purchase", 20, 5700, "VTI" ])
      expect(buy.security.instrument_class).to eq(Instruments::InstrumentClass::Etf)

      sell = InvestmentTransaction.find_by!(trade_date: Date.new(2026, 3, 24))
      expect([ category(sell), sell.quantity, sell.amount_usd ]).to eq([ "Sale", 5, 1450 ])

      gain = txn("Capital Gain (LT)")
      expect([ gain.transaction_type.code, gain.income_usd, gain.security.instrument_class ]).to eq([ "CGDIST", 31.2, Instruments::InstrumentClass::MutualFund ])
      expect(txn("Dividend Reinvestment").cost_usd).to eq(27.41)
      expect(txn("Account Service Fee").amount_usd).to eq(20)
      # An exchange into a fund is a purchase of it.
      expect(category(txn("Exchange"))).to eq("Purchase")
      expect(category(txn("Funds Received"))).to eq("Deposit")
    end

    include_examples "an idempotent import", "vanguard", nil
  end

  describe "Interactive Brokers" do
    it "reads each section of the activity statement" do
      result = import("interactive_brokers", account: nil)

      expect(result.errors).to be_empty
      expect(result.imported).to eq(10)
      account = Account.find_by!(account_number: "U7654321")
      expect(account.broker.name).to eq("Interactive Brokers")

      buy = InvestmentTransaction.find_by!(trade_date: Date.new(2026, 1, 15))
      expect([ category(buy), buy.quantity, buy.amount_usd, buy.cost_usd, buy.commissions_usd ]).to eq([ "Purchase", 25, 3356, 3356, 1 ])
      sell = InvestmentTransaction.find_by!(trade_date: Date.new(2026, 3, 3))
      # IBKR reports the basis a sale gives up; the ledger relieves it.
      expect([ category(sell), sell.quantity, sell.amount_usd, sell.cost_usd ]).to eq([ "Sale", 5, 941, 671.2 ])

      reinvest = InvestmentTransaction.joins(:transaction_type).find_by!(transaction_types: { code: "REINVEST" })
      expect([ reinvest.quantity, reinvest.security.ticker ]).to eq([ 0.5512, "SCHD" ])

      dividend = InvestmentTransaction.dividends.sole
      expect([ dividend.income_usd, dividend.security ]).to eq([ 15, reinvest.security ])
      expect(txn("US Tax")).to have_attributes(amount_usd: 1.5, tax_withheld: 1.5)
      expect(txn("Monthly Minimum Fee").amount_usd).to eq(10)
      expect(txn("Credit Interest").income_usd).to eq(12.34)
      expect(category(txn("Electronic Fund Transfer"))).to eq("Deposit")

      transfer = InvestmentTransaction.joins(:transaction_type).find_by!(transaction_types: { code: "SEC-IN" })
      expect([ transfer.quantity, transfer.amount_usd, transfer.security.ticker ]).to eq([ 8, 1928, "AAPL" ])

      # ClosedLot detail, subtotals and FX conversions are not transactions.
      expect(InvestmentTransaction.where(trade_date: Date.new(2026, 2, 3)).pluck(:description)).to eq([ "Balance of Monthly Minimum Fee for Jan 2026" ])
      expect(InvestmentTransaction.joins(:transaction_type).where(transaction_types: { code: "OPTION" }).sole.security).to be_nil

      expect(Positions::Ledger.totals(account_id: account.id, security_id: buy.security_id).to_h)
        .to include(quantity: 20, cost: 2684.8)
    end

    include_examples "an idempotent import", "interactive_brokers", nil
  end

  describe "Robinhood" do
    let(:account) { create(:account) }

    it "reads multi-line descriptions and stops at the disclaimer" do
      result = import("robinhood", account: account)

      expect(result.errors).to be_empty
      expect(result.imported).to eq(9)

      buy = txn("Amazon")
      expect([ category(buy), buy.quantity, buy.cost_usd, buy.description ]).to eq([ "Purchase", 2, 403.82, "Amazon" ])
      expect(buy.security.cusip).to eq("023135106")
      expect(txn("SoFi")).to have_attributes(quantity: 5, amount_usd: 75.59)

      expect(InvestmentTransaction.joins(:transaction_type).find_by!(transaction_types: { code: "REINVEST" }).quantity).to eq(0.0108)
      expect(txn("Cash Div").income_usd).to eq(2.6)
      expect(txn("Foreign Tax").tax_withheld).to eq(0.54)
      expect(txn("Gold Subscription").amount_usd).to eq(5)
      expect(category(txn("NVIDIA"))).to eq("Transfer In")
      expect(category(txn("HIMS"))).to eq("Option")
      expect(txn("HIMS").security).to be_nil
      expect(txn("ACH Deposit").amount_usd).to eq(6000)
    end

    include_examples "an idempotent import", "robinhood", -> { account }
  end

  it "keeps two genuinely identical rows in one file" do
    account = create(:account)
    row = %("2/2/2026","2/2/2026","2/3/2026","F","Ford","Buy","1","$10.00","($10.00)")
    csv = StringIO.new(([ Importers::Presets::Robinhood::HEADERS.map { |h| %("#{h}") }.join(","), row, row ]).join("\n"))

    result = described_class.new(source: csv, preset: Importers::Presets.find("robinhood"), target_account: account).call

    expect(result.imported).to eq(2)
  end

  it "reports a row it can't read and imports the rest" do
    account = create(:account)
    csv = StringIO.new(<<~CSV)
      "Date","Action","Symbol","Description","Quantity","Price","Fees & Comm","Amount"
      "someday","Buy","BND","BOND ETF","1","$73","","-$73"
      "04/27/2026","Buy","BND","BOND ETF","1","$73","","-$73"
    CSV

    result = described_class.new(source: csv, preset: Importers::Presets.find("schwab"), target_account: account).call

    expect(result.imported).to eq(1)
    expect(result.errors.sole[:error]).to match(/Line 2: “someday” isn't a date/)
  end
end
