require "rails_helper"

RSpec.describe Allocation::RebalancePlan do
  let(:today)   { Date.new(2026, 11, 30) }
  let(:taxable) { create(:account, name: "Brokerage") }
  let(:ira)     { create(:account, name: "Roth IRA", tax_treatment: Account::TaxTreatment::RothIra) }

  def hold(asset_class, value, account: taxable, security: create(:security), quantity: value / 100.0,
           cost_basis: value, acquisition_date: nil)
    create(:position_snapshot, account: account, security: security, asset_class: asset_class,
                               market_value: value, quantity: quantity, price: value / quantity,
                               cost_basis: cost_basis, acquisition_date: acquisition_date)
  end

  def plan(new_cash: 0.0)
    described_class.new(target: AllocationTarget.first, new_cash: new_cash, today: today).call
  end

  def targets(mix, band: 5)
    AllocationTarget.create!(targets: mix, drift_band_pct: band)
  end

  it "says so when the household has no targets" do
    hold("Equity", 1_000)
    expect(plan).to include(status: "no_targets", trades: [])
  end

  it "suggests nothing while every class is inside its band" do
    hold("Equity", 6_400)
    hold("Fixed Income", 3_600)
    targets({ "Equity" => 60, "Fixed Income" => 40 })

    expect(plan).to include(status: "within_band", trades: [])
  end

  it "sells inside the tax-advantaged account first and buys with the proceeds there" do
    vti = create(:security, ticker: "VTI")
    hold("Equity", 5_000, account: ira, security: vti, cost_basis: 1_000)
    hold("Equity", 3_000, account: taxable, cost_basis: 1_000)
    hold("Fixed Income", 2_000, account: ira, security: create(:security, ticker: "BND"))
    targets({ "Equity" => 50, "Fixed Income" => 50 })

    result = plan
    sells = result[:trades].select { |t| t[:action] == "sell" }
    buys  = result[:trades].select { |t| t[:action] == "buy" }

    expect(sells.sole).to include(account_name: "Roth IRA", security_label: "VTI", amount: 3_000.0,
                                  tax_advantaged: true, short_term_gain: 0.0, long_term_gain: 0.0)
    expect(buys.sole).to include(account_name: "Roth IRA", security_label: "BND", asset_class: "Fixed Income",
                                 amount: 3_000.0)
    expect(result[:totals]).to include(sells: 3_000.0, buys: 3_000.0, total_gain: 0.0)
    expect(result[:classes].map { |c| [ c[:asset_class], c[:after_pct] ] })
      .to contain_exactly([ "Equity", 50.0 ], [ "Fixed Income", 50.0 ])
  end

  it "in a taxable account sells loss lots, then the smallest long-term gain, and avoids short-term gains" do
    stock = create(:security, ticker: "VTI")
    hold("Equity", 8_000, security: stock, quantity: 80, cost_basis: 7_200)
    hold("Fixed Income", 2_000)
    lot = ->(acquired, basis) {
      create(:investment_lot, account: taxable, security: stock, quantity: 20, cost_basis: basis, acquired_date: acquired)
    }
    lot.call(today - 3.years, 1_000)   # long-term, gain 1,000 (50% of proceeds)
    lot.call(today - 2.years, 1_800)   # long-term, gain 200 (10%)
    lot.call(today - 3.months, 1_900)  # short-term, gain 100 (5%) — cheapest ratio, but short-term
    lot.call(today - 2.years, 2_500)   # long-term, loss 500
    targets({ "Equity" => 50, "Fixed Income" => 50 })

    result = plan
    sell = result[:trades].find { |t| t[:action] == "sell" }

    expect(sell[:amount]).to eq(3_000.0)
    expect(sell[:lots].map { |l| [ l[:proceeds], l[:gain], l[:term] ] })
      .to eq([ [ 2_000.0, -500.0, "long" ], [ 1_000.0, 100.0, "long" ] ])
    expect(sell[:quantity]).to eq(30.0)
    expect(sell[:reason]).to eq("Harvests a loss; long-term lots with the smallest gain.")
    expect(result[:totals]).to include(short_term_gain: 0.0, long_term_gain: -400.0, total_gain: -400.0)
  end

  it "reaches for a short-term lot only once the long-term ones are gone" do
    stock = create(:security)
    hold("Equity", 9_000, security: stock, quantity: 90, cost_basis: 0)
    hold("Fixed Income", 1_000)
    create(:investment_lot, account: taxable, security: stock, quantity: 30, cost_basis: 2_000, acquired_date: today - 2.years)
    create(:investment_lot, account: taxable, security: stock, quantity: 60, cost_basis: 5_400, acquired_date: today - 1.month)
    targets({ "Equity" => 50, "Fixed Income" => 50 })

    sell = plan[:trades].find { |t| t[:action] == "sell" }
    expect(sell[:lots].map { |l| [ l[:proceeds], l[:term], l[:gain] ] })
      .to eq([ [ 3_000.0, "long", 1_000.0 ], [ 1_000.0, "short", 100.0 ] ])
    expect(sell).to include(long_term_gain: 1_000.0, short_term_gain: 100.0)
  end

  it "spends new cash on the underweight classes instead of selling" do
    hold("Equity", 7_000)
    hold("Fixed Income", 3_000)
    targets({ "Equity" => 60, "Fixed Income" => 40 })

    result = plan(new_cash: 2_000)

    expect(result[:trades].map { |t| t[:action] }.uniq).to eq([ "buy" ])
    expect(result[:trades].map { |t| [ t[:asset_class], t[:amount], t[:account_name] ] })
      .to contain_exactly([ "Fixed Income", 1_800.0, nil ], [ "Equity", 200.0, nil ])
    expect(result[:post_total]).to eq(12_000.0)
    expect(result[:totals]).to include(sells: 0.0, buys: 2_000.0)
  end

  it "still sells when new cash can't pull a class back inside its band" do
    hold("Equity", 9_000, account: ira)
    hold("Fixed Income", 1_000, account: ira)
    targets({ "Equity" => 50, "Fixed Income" => 50 })

    result = plan(new_cash: 1_000)
    # Post-cash total 11,000, so 5,500 each. The cash all goes to bonds
    # (1,000 → 2,000), which is still 32 points under; equities sell 3,500
    # and the proceeds finish the bonds.
    sell = result[:trades].find { |t| t[:action] == "sell" }
    expect(sell[:amount]).to eq(3_500.0)
    expect(result[:totals]).to include(sells: 3_500.0, buys: 4_500.0)
    expect(result[:classes].map { |c| c[:after_pct] }).to eq([ 50.0, 50.0 ])
  end

  it "flags a loss sale when the security was bought in the last 30 days" do
    stock = create(:security, ticker: "VXUS")
    hold("Equity", 8_000, security: stock, quantity: 80, cost_basis: 10_000, acquisition_date: today - 2.years)
    hold("Fixed Income", 2_000)
    create(:investment_transaction, account: ira, security: stock, trade_date: today - 10,
                                    transaction_type: create(:transaction_type, :purchase))
    targets({ "Equity" => 50, "Fixed Income" => 50 })

    result = plan
    sell = result[:trades].find { |t| t[:action] == "sell" }
    expect(sell[:wash_sale]).to include(source: "recent_purchase", purchase_account: "Roth IRA", permanent: true,
                                        purchase_date: (today - 10).iso8601)
    expect(result[:warnings].join).to include("wash sale")
  end

  it "ranks lots without a cost basis last and leaves their gain out of the totals" do
    known   = create(:security)
    unknown = create(:security)
    hold("Equity", 2_000, security: unknown, cost_basis: 0)
    hold("Equity", 6_000, security: known, cost_basis: 5_000, acquisition_date: today - 3.years)
    hold("Fixed Income", 2_000)
    targets({ "Equity" => 40, "Fixed Income" => 60 })

    result = plan
    sells = result[:trades].select { |t| t[:action] == "sell" }
    expect(sells.map { |t| [ t[:security_id], t[:amount], t[:basis_unknown] ] })
      .to eq([ [ known.id, 4_000.0, false ] ])

    targets_row = AllocationTarget.first
    targets_row.update!(targets: { "Equity" => 10, "Fixed Income" => 90 })
    result = plan
    sells = result[:trades].select { |t| t[:action] == "sell" }
    expect(sells.map { |t| [ t[:security_id], t[:basis_unknown] ] }).to eq([ [ known.id, false ], [ unknown.id, true ] ])
    expect(result[:totals][:long_term_gain]).to eq(1_000.0)
    expect(result[:warnings].join).to include("no known cost basis")
  end
end
