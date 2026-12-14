require "rails_helper"

RSpec.describe Audits::DuplicateTransactions do
  let(:account)  { create(:account, name: "Parametric") }
  let(:fee_type) { create(:transaction_type, code: "FEE", category: TransactionType::Category::FEES) }

  def fee(created_at:, **overrides)
    create(:investment_transaction, { account: account, security: nil, transaction_type: fee_type, quantity: 0,
                                      trade_date: Date.current - 10, amount_usd: 7731.44,
                                      description: "ADVISORY FEE", created_at: created_at }.merge(overrides))
  end

  def payment(created_at:, **overrides)
    create(:cash_transaction, { account: account, transaction_date: Date.current - 10, amount: -1400,
                                description: "Zelle payment to Susana Catala 29585077922",
                                created_at: created_at }.merge(overrides))
  end

  def open_issues = Issue.active.where("key LIKE 'duplicate_transactions:%'")

  it "reports an investment row that a later sync imported again" do
    fee(created_at: 3.days.ago)
    fee(created_at: 2.days.ago, security: create(:security))
    fee(created_at: 1.day.ago)

    described_class.new.call

    issue = open_issues.sole
    expect(issue.title).to eq("Parametric: 2 investment transactions may be counted twice")
    expect(issue.body).to include("7731.44 · ADVISORY FEE × 3")
    expect(issue.severity).to eq(Severity::Error)
  end

  it "reports a cash row that arrived again under other casing" do
    payment(created_at: 5.days.ago, description: "ZELLE PAYMENT TO SUSANA CATALA 29585077922")
    payment(created_at: 1.day.ago)

    described_class.new.call

    expect(open_issues.sole.title).to eq("Parametric: 1 transaction may be counted twice")
  end

  it "leaves identical transactions that arrived together alone" do
    arrived = 2.days.ago
    6.times { payment(created_at: arrived, description: "Alaska Airlines", amount: -556.20) }
    2.times { fee(created_at: arrived) }

    described_class.new.call

    expect(open_issues).to be_empty
  end

  it "does not pair rows that differ in account, date or amount" do
    fee(created_at: 3.days.ago)
    fee(created_at: 1.day.ago, account: create(:account))
    fee(created_at: 1.day.ago, trade_date: Date.current - 11)
    fee(created_at: 1.day.ago, amount_usd: 1568.70)

    described_class.new.call

    expect(open_issues).to be_empty
  end

  it "stays dismissed while the same rows are all there is" do
    fee(created_at: 3.days.ago)
    fee(created_at: 1.day.ago)
    described_class.new.call
    open_issues.sole.dismiss!

    described_class.new.call

    expect(open_issues).to be_empty
  end

  it "reports afresh when another copy arrives" do
    fee(created_at: 3.days.ago)
    fee(created_at: 2.days.ago)
    described_class.new.call
    open_issues.sole.dismiss!
    fee(created_at: 1.hour.ago - 1.day)

    described_class.new.call

    expect(open_issues.sole.title).to eq("Parametric: 2 investment transactions may be counted twice")
  end

  it "closes its report once the copies are gone" do
    fee(created_at: 3.days.ago)
    copy = fee(created_at: 1.day.ago)
    described_class.new.call
    copy.destroy!

    described_class.new.call

    expect(open_issues).to be_empty
  end
end
