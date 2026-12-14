require "rails_helper"

RSpec.describe Positions::ResolvedCostBasis do
  let(:security) { create(:security) }
  let(:account)  { create(:account) }
  let(:purchase) { create(:transaction_type, :purchase) }

  def lots(quantity:, cost_basis:)
    create(:investment_lot, security: security, account: account, quantity: quantity, cost_basis: cost_basis)
  end

  def bought(quantity:, amount:)
    create(:investment_transaction, security: security, account: account, transaction_type: purchase,
           quantity: quantity, amount_usd: -amount)
  end

  def resolve(quantity:, snapshot:)
    described_class.new([ security.id ]).resolve(security.id, quantity: quantity, snapshot_cost_basis: snapshot)
  end

  source = Positions::ResolvedCostBasis::Source

  [
    # [description, lot qty, lot cost, ledger qty/amount, snapshot, expected basis, expected source]
    [ "lots covering >= 95% win over the snapshot", 96.0, 900.0, nil, 1_000.0, 900.0, source::Lots ],
    [ "lots covering < 95% fall back to the snapshot", 10.0, 50.0, nil, 1_000.0, 1_000.0, source::Snapshot ],
    [ "no lots and a zero snapshot use the ledger", nil, nil, [ 100.0, 700.0 ], 0.0, 700.0, source::Computed ],
    [ "no lots with a snapshot basis keep it", nil, nil, [ 100.0, 700.0 ], 1_000.0, 1_000.0, source::Snapshot ],
    [ "nothing to go on reports none", nil, nil, nil, 0.0, 0.0, source::None ]
  ].each do |desc, lot_qty, lot_cost, ledger, snapshot, expected_basis, expected_source|
    it desc do
      lots(quantity: lot_qty, cost_basis: lot_cost) if lot_qty
      bought(quantity: ledger[0], amount: ledger[1]) if ledger

      result = resolve(quantity: 100.0, snapshot: snapshot)
      expect(result.cost_basis).to be_within(0.01).of(expected_basis)
      expect(result.source).to eq(expected_source)
    end
  end

  it "reports lot coverage against the held quantity" do
    lots(quantity: 25.0, cost_basis: 100.0)
    expect(described_class.new([ security.id ]).lot_coverage(security.id, quantity: 100.0)).to eq(0.25)
  end
end

RSpec.describe Positions::CostBasisCalculator do
  let(:security) { create(:security) }
  let(:account)  { create(:account) }

  it "averages in current share units, so a split doesn't inflate the per-share cost" do
    create(:investment_transaction, security: security, account: account, transaction_type: create(:transaction_type, :purchase),
           quantity: 10, amount_usd: -1000, trade_date: Date.new(2026, 1, 5))
    CorporateAction.create!(security: security, kind: "split", ratio: 4, ex_date: Date.new(2026, 2, 1), source: "tiingo")
    create(:investment_transaction, security: security, account: account, transaction_type: create(:transaction_type, :sale),
           quantity: -20, amount_usd: 900, trade_date: Date.new(2026, 3, 5))

    coverage = described_class.new([ security.id ]).coverage(security.id, current_quantity: 20.0)

    expect(coverage.bought_quantity).to eq(40.0)
    expect(coverage.sold_quantity).to eq(20.0)
    expect(coverage.avg_cost_per_share).to eq(25.0)
    expect(coverage.cost_basis).to eq(500.0)
  end
end
