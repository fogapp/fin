require "rails_helper"

RSpec.describe Fees::Report do
  let(:from)     { Date.new(2026, 9, 1) }
  let(:to)       { Date.new(2026, 11, 30) }
  let(:checking) { create(:account, name: "Checking") }
  let(:card)     { create(:account, name: "Sapphire") }
  let(:brokerage) { create(:account, name: "Brokerage") }

  def cash!(account, description, amount, date, **attrs)
    create(:cash_transaction, account: account, description: description, amount: amount,
                              transaction_date: date, **attrs)
  end

  subject(:report) { described_class.call(from: from, to: to) }

  before do
    cash!(checking, "OVERDRAFT ITEM FEE", -35, Date.new(2026, 9, 14))
    cash!(checking, "OVERDRAFT FEE REFUND", 35, Date.new(2026, 9, 16))
    cash!(card, "FOREIGN TRANSACTION FEE", -4.5, Date.new(2026, 10, 3), source: "credit_card", transaction_type: "Sale")
    cash!(card, "PURCHASE INTEREST CHARGE", -61.12, Date.new(2026, 11, 2), source: "credit_card", transaction_type: "Sale")
    # Not fees: groceries, a transfer leg, a pending row, and outside the window.
    cash!(checking, "WHOLE FOODS", -82, Date.new(2026, 10, 5))
    leg = cash!(checking, "MONTHLY SERVICE FEE", -12, Date.new(2026, 10, 9))
    create(:transfer, :confirmed, amount: 12, from_transaction_id: leg.id, from_transaction_type: "CashTransaction",
                                  counterparty_account: create(:account, name: "Elsewhere")).sync_transfer_ids
    cash!(checking, "MONTHLY SERVICE FEE", -12, Date.new(2026, 11, 9), pending: true)
    cash!(checking, "MONTHLY SERVICE FEE", -12, Date.new(2026, 8, 9))

    fee_type = create(:transaction_type, code: "FEE", category: TransactionType::Category::FEES)
    buy_type = create(:transaction_type, :purchase)
    create(:investment_transaction, account: brokerage, transaction_type: fee_type,
                                    description: "Quarterly advisory fee", amount_usd: 250, trade_date: Date.new(2026, 10, 1))
    create(:investment_transaction, account: brokerage, transaction_type: buy_type,
                                    commissions_usd: 4.95, amount_usd: 1000, trade_date: Date.new(2026, 10, 20))
    create(:investment_transaction, account: brokerage, transaction_type: buy_type,
                                    commissions_usd: 0, amount_usd: 1000, trade_date: Date.new(2026, 10, 21))
  end

  it "totals fees paid and refunded across both ledgers" do
    expect(report[:totals]).to eq(
      paid: 355.57, refunded: 35.0, net: 320.57,
      avoidable: 65.62, # overdraft net of its refund, foreign transaction, interest
      count: 5
    )
  end

  it "breaks fees down by kind, largest first, with the refund netted" do
    rows = report[:by_kind].to_h { |r| [ r[:kind], r.slice(:total, :count, :refunded) ] }
    expect(report[:by_kind].first[:kind]).to eq("advisory")
    expect(rows["overdraft"]).to eq(total: 0.0, count: 1, refunded: 35.0)
    expect(rows["commission"]).to eq(total: 4.95, count: 1, refunded: 0.0)
    expect(rows).not_to have_key("maintenance")
  end

  it "sums each account" do
    expect(report[:by_account].map { |r| [ r[:account_name], r[:total] ] })
      .to eq([ [ "Brokerage", 254.95 ], [ "Sapphire", 65.62 ], [ "Checking", 0.0 ] ])
  end

  it "fills every month of the window, by group" do
    expect(report[:monthly]).to eq([
      { month: "2026-09", banking: 0.0,  interest: 0.0,   investing: 0.0 },
      { month: "2026-10", banking: 4.5,  interest: 0.0,   investing: 254.95 },
      { month: "2026-11", banking: 0.0,  interest: 61.12, investing: 0.0 }
    ])
  end

  it "lists the rows newest first, refunds negative" do
    expect(report[:items].map { |i| [ i[:date], i[:kind], i[:amount] ] }).to eq([
      [ "2026-11-02", "interest", 61.12 ],
      [ "2026-10-20", "commission", 4.95 ],
      [ "2026-10-03", "foreign_transaction", 4.5 ],
      [ "2026-10-01", "advisory", 250.0 ],
      [ "2026-09-16", "overdraft", -35.0 ],
      [ "2026-09-14", "overdraft", 35.0 ]
    ])
    expect(report[:items_truncated]).to be(false)
  end
end
