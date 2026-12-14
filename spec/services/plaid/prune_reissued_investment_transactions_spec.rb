require "rails_helper"

RSpec.describe Plaid::PruneReissuedInvestmentTransactions do
  let(:plaid_item)    { create(:plaid_item) }
  let(:plaid_account) { create(:plaid_account, plaid_item: plaid_item, account: create(:account)) }
  let(:account)       { plaid_account.account }
  let(:client)        { instance_double(PlaidClient) }
  let(:fee_type)      { create(:transaction_type, code: "FEE", category: TransactionType::Category::FEES) }
  let(:date)          { Date.current - 40 }

  before { allow(PlaidClient).to receive(:new).and_return(client) }

  def plaid_fee(id, overrides = {})
    double({ investment_transaction_id: id, account_id: plaid_account.plaid_account_id, security_id: nil, date: date,
             quantity: 0.0, price: 0.0, amount: 7731.44, fees: 0.0, type: "fee", subtype: "",
             name: "ADVISORY FEE" }.merge(overrides))
  end

  def ledger_fee(id, overrides = {})
    create(:investment_transaction, { account: account, security: nil, transaction_type: fee_type, trade_date: date,
                                      quantity: 0, amount_usd: 7731.44, description: "ADVISORY FEE",
                                      source_row_hash: id }.merge(overrides))
  end

  def plaid_reports(txns)
    allow(client).to receive(:get_investment_transactions).and_return(
      double(investment_transactions: txns, securities: [], total_investment_transactions: txns.size)
    )
  end

  it "removes the copies beyond what Plaid reports, keeping the id Plaid still uses" do
    ledger_fee("old-1", created_at: 3.days.ago)
    ledger_fee("old-2", created_at: 2.days.ago)
    ledger_fee("current", created_at: 1.day.ago)
    plaid_reports([ plaid_fee("current") ])

    result = described_class.new(plaid_item, dry_run: false).call

    expect(result.removed).to eq(2)
    expect(InvestmentTransaction.pluck(:source_row_hash)).to eq([ "current" ])
  end

  it "keeps the oldest copy when Plaid has moved on to an id the ledger never saw" do
    ledger_fee("old-1", created_at: 3.days.ago)
    ledger_fee("old-2", created_at: 2.days.ago)
    plaid_reports([ plaid_fee("brand-new") ])

    described_class.new(plaid_item, dry_run: false).call

    expect(InvestmentTransaction.pluck(:source_row_hash)).to eq([ "old-1" ])
  end

  it "only lists the surplus on a dry run" do
    ledger_fee("old-1")
    ledger_fee("old-2")
    plaid_reports([ plaid_fee("old-2") ])

    result = nil
    expect { result = described_class.new(plaid_item).call }.not_to change(InvestmentTransaction, :count)
    expect(result.surplus.map(&:source_row_hash)).to eq([ "old-1" ])
    expect(result.removed).to eq(0)
  end

  it "leaves as many rows as Plaid reports when two transactions are genuinely identical" do
    ledger_fee("a")
    ledger_fee("b")
    plaid_reports([ plaid_fee("a"), plaid_fee("b") ])

    expect { described_class.new(plaid_item, dry_run: false).call }.not_to change(InvestmentTransaction, :count)
  end

  it "reports what Plaid itself lists twice, and keeps it" do
    ledger_fee("a")
    ledger_fee("b")
    ledger_fee("old")
    plaid_reports([ plaid_fee("a"), plaid_fee("b") ])

    result = described_class.new(plaid_item, dry_run: false).call

    expect(result.surplus.map(&:source_row_hash)).to eq([ "old" ])
    group, held = result.repeats.sole
    expect(group.map { |c| c.txn.investment_transaction_id }).to eq(%w[a b])
    expect(held).to eq(3)
  end

  # Plaid returns every transaction in one JPMorgan account as two rows that
  # differ only in id. Its count of two is not two transactions.
  it "keeps one of each where Plaid reports the whole account twice over" do
    names = %w[SEA ARM ASML TEVA CNQ]
    names.each { |n| 2.times { |i| ledger_fee("#{n}-#{i}", description: n) } }
    plaid_reports(names.flat_map { |n| 2.times.map { |i| plaid_fee("#{n}-#{i}", name: n) } })

    result = described_class.new(plaid_item, dry_run: false).call

    expect(result.removed).to eq(5)
    expect(InvestmentTransaction.group(:description).count.values).to all(eq(1))
    expect(result.doubled.map { |s| s.account }.uniq).to eq([ account ])
    expect(result.repeats).to be_empty
  end

  it "counts a row Plaid returned on two pages once" do
    ledger_fee("a")
    ledger_fee("old")
    plaid_reports([ plaid_fee("a"), plaid_fee("a") ])

    result = described_class.new(plaid_item, dry_run: false).call

    expect(InvestmentTransaction.pluck(:source_row_hash)).to eq([ "a" ])
    expect(result.repeats).to be_empty
  end

  describe "rows Plaid re-issued and then stopped reporting" do
    def copy(id, at, **overrides)
      ledger_fee(id, { description: "VINTAGE 2022", created_at: at, origin: LedgerOrigin::PLAID }.merge(overrides))
    end

    before { plaid_reports([ plaid_fee("current") ]) }

    it "keeps the oldest of copies that arrived on separate occasions" do
      copy("first", 3.days.ago)
      copy("second", 2.days.ago)
      copy("third", 1.day.ago)

      result = described_class.new(plaid_item, dry_run: false).call

      expect(result.dropped.map(&:source_row_hash)).to match_array(%w[second third])
      expect(InvestmentTransaction.where(description: "VINTAGE 2022").pluck(:source_row_hash)).to eq([ "first" ])
    end

    it "keeps the copy whose id Plaid still reports, with other content" do
      copy("first", 3.days.ago)
      copy("retyped", 2.days.ago)
      copy("third", 1.day.ago)
      plaid_reports([ plaid_fee("current"), plaid_fee("retyped", name: "VINTAGE 2022 - RETURN OF CAPITAL") ])

      described_class.new(plaid_item, dry_run: false).call

      expect(InvestmentTransaction.where(description: "VINTAGE 2022").pluck(:source_row_hash)).to eq([ "retyped" ])
    end

    it "leaves identical rows that arrived together" do
      arrived = 2.days.ago
      copy("a", arrived)
      copy("b", arrived)

      expect(described_class.new(plaid_item, dry_run: false).call.dropped).to be_empty
    end

    it "leaves rows that did not come from Plaid" do
      copy("first", 3.days.ago, origin: LedgerOrigin::FILE)
      copy("second", 1.day.ago, origin: LedgerOrigin::MANUAL)

      expect(described_class.new(plaid_item, dry_run: false).call.dropped).to be_empty
    end

    it "leaves rows on a date Plaid reports nothing for" do
      copy("first", 3.days.ago, trade_date: date - 5)
      copy("second", 1.day.ago, trade_date: date - 5)

      expect(described_class.new(plaid_item, dry_run: false).call.dropped).to be_empty
    end
  end

  it "never touches rows Plaid does not report" do
    ledger_fee("manual-1", description: "Entered by hand")
    ledger_fee("manual-2", description: "Entered by hand")
    plaid_reports([ plaid_fee("current") ])

    expect { described_class.new(plaid_item, dry_run: false).call }.not_to change(InvestmentTransaction, :count)
  end

  it "removes nothing when a row Plaid reports cannot be read" do
    ledger_fee("old-1")
    ledger_fee("old-2")
    plaid_reports([ plaid_fee("old-2"), plaid_fee("broken", date: nil) ])

    expect { described_class.new(plaid_item, dry_run: false).call }.to raise_error(NoMethodError)
    expect(InvestmentTransaction.count).to eq(2)
  end

  # Two real, identical rows; Plaid's pages come back one short. Its count
  # would read 1 against the ledger's 2.
  it "removes nothing when Plaid returns fewer rows than it says there are" do
    ledger_fee("a")
    ledger_fee("b")
    allow(client).to receive(:get_investment_transactions).and_return(
      double(investment_transactions: [ plaid_fee("a") ], securities: [], total_investment_transactions: 2),
      double(investment_transactions: [], securities: [], total_investment_transactions: 2)
    )

    expect { described_class.new(plaid_item, dry_run: false).call }
      .to raise_error(Plaid::InvestmentTransactionSync::IncompleteWindow)
    expect(InvestmentTransaction.count).to eq(2)
  end

  it "waits out Plaid's rate limit and then reads the window" do
    ledger_fee("old-1")
    ledger_fee("current")
    limited = Plaid::ApiError.new(code: 429, response_body: { error_type: "RATE_LIMIT_EXCEEDED", error_code: "INVESTMENTS_LIMIT" }.to_json)
    page = double(investment_transactions: [ plaid_fee("current") ], securities: [], total_investment_transactions: 1)
    calls = 0
    allow(client).to receive(:get_investment_transactions) { (calls += 1) == 1 ? raise(limited) : page }
    allow_any_instance_of(Plaid::InvestmentTransactionSync).to receive(:sleep)

    result = described_class.new(plaid_item, dry_run: false).call

    expect(result.removed).to eq(1)
    expect(InvestmentTransaction.pluck(:source_row_hash)).to eq([ "current" ])
  end

  it "gives up, removing nothing, when the rate limit does not lift" do
    ledger_fee("old-1")
    ledger_fee("current")
    limited = Plaid::ApiError.new(code: 429, response_body: { error_type: "RATE_LIMIT_EXCEEDED" }.to_json)
    allow(client).to receive(:get_investment_transactions).and_raise(limited)
    allow_any_instance_of(Plaid::InvestmentTransactionSync).to receive(:sleep)

    expect { described_class.new(plaid_item, dry_run: false).call }.to raise_error(Plaid::ApiError)
    expect(client).to have_received(:get_investment_transactions).exactly(5).times
    expect(InvestmentTransaction.count).to eq(2)
  end

  it "removes nothing when the fetch fails" do
    ledger_fee("old-1")
    ledger_fee("old-2")
    allow(client).to receive(:get_investment_transactions).and_raise(Plaid::ApiError.new(code: 500, response_body: "{}"))

    expect { described_class.new(plaid_item, dry_run: false).call }.to raise_error(Plaid::ApiError)
    expect(InvestmentTransaction.count).to eq(2)
  end
end
