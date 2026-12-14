require "rails_helper"

RSpec.describe Plaid::DoubledFeed do
  let(:global) { create(:account, name: "Global") }
  let(:other)  { create(:account, name: "Parametric") }

  def row(account, name, date: Date.new(2026, 11, 10), amount: 100)
    txn = double(investment_transaction_id: SecureRandom.hex(8), date: date, amount: amount, quantity: 1, name: name)
    Plaid::InvestmentTransactionSync::Candidate.new(
      txn: txn, account: account, security: nil, code: "BUY",
      fingerprint: Plaid::InvestmentFingerprint.of_plaid(txn, account_id: account.id, code: "BUY")
    )
  end

  def twice(account, names, **opts) = names.flat_map { |name| 2.times.map { row(account, name, **opts) } }

  it "halves the count of everything in an account Plaid reports twice over" do
    rows = twice(global, %w[a b c d e])

    verdict = described_class.judge(rows)

    expect(verdict.counts.values).to all(eq(1))
    expect(verdict.doubled.map(&:account).uniq).to eq([ global ])
  end

  it "leaves an ordinary account's occasional identical pair as two" do
    rows = %w[a b c d e f g h i].map { |name| row(other, name) } + twice(other, %w[pair])

    verdict = described_class.judge(rows)

    expect(verdict.counts[rows.last.fingerprint]).to eq(2)
    expect(verdict.doubled).to be_empty
  end

  it "does not judge an account on a handful of rows" do
    rows = twice(global, %w[a b c])

    expect(described_class.judge(rows).counts.values).to all(eq(2))
  end

  it "judges each account on its own" do
    rows = twice(global, %w[a b c d e]) + %w[a b c d e].map { |name| row(other, name) } + twice(other, %w[pair])

    counts = described_class.judge(rows).counts

    expect(rows.first(10).map { |c| counts[c.fingerprint] }).to all(eq(1))
    expect(counts[rows.last.fingerprint]).to eq(2)
  end

  it "finds the months a feed was doubled within a longer history" do
    single  = %w[a b c d e].map { |name| row(global, name, date: Date.new(2026, 6, 10)) }
    doubled = twice(global, %w[a b c d e], date: Date.new(2026, 11, 10))
    pair    = twice(global, %w[pair], date: Date.new(2026, 6, 20))

    verdict = described_class.judge(single + doubled + pair)

    expect(verdict.doubled.map(&:month)).to eq([ Date.new(2026, 11, 1) ])
    expect(doubled.map { |c| verdict.counts[c.fingerprint] }).to all(eq(1))
    expect(verdict.counts[pair.first.fingerprint]).to eq(2)
  end

  it "counts two real identical transactions in a doubled account as two, and a row sent once as one" do
    rows = twice(global, %w[a b c d e f g h i j k]) + twice(global, %w[real-pair]) + twice(global, %w[real-pair]) + [ row(global, "once") ]

    counts = described_class.judge(rows).counts

    expect(counts[rows[-2].fingerprint]).to eq(2)
    expect(counts[rows.last.fingerprint]).to eq(1)
  end
end
