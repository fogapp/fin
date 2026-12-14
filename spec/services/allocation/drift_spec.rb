require "rails_helper"

RSpec.describe Allocation::Drift do
  def hold(asset_class, value, account: taxable)
    create(:position_snapshot, account: account, security: create(:security),
                               asset_class: asset_class, market_value: value, quantity: 10, cost_basis: value)
  end

  let(:taxable) { create(:account) }

  it "groups the current positions the way the allocation widget does" do
    hold("Equity", 7_000)
    hold("Fixed Income", 2_000)
    hold(nil, 500)
    hold("", 500)

    drift = described_class.new(target: nil)
    expect(drift.values_by_class).to eq("Equity" => 7_000.0, "Fixed Income" => 2_000.0, "Other" => 1_000.0)
    expect(drift.total_value).to eq(10_000.0)
    # No targets: rows carry the current mix only.
    expect(drift.rows.map { |r| [ r.asset_class, r.current_pct, r.target_pct, r.out_of_band ] })
      .to eq([ [ "Equity", 70.0, nil, false ], [ "Fixed Income", 20.0, nil, false ], [ "Other", 10.0, nil, false ] ])
  end

  it "measures drift in points and dollars against the band" do
    hold("Equity", 7_000)
    hold("Fixed Income", 2_500)
    hold("Crypto", 500)
    target = AllocationTarget.create!(targets: { "Equity" => 60, "Fixed Income" => 35, "Cash" => 5 })

    rows = described_class.new(target: target).rows.index_by(&:asset_class)

    expect(rows["Equity"]).to have_attributes(current_pct: 70.0, target_pct: 60.0, drift_pct: 10.0,
                                              drift_value: 1_000.0, out_of_band: true)
    expect(rows["Fixed Income"]).to have_attributes(drift_pct: -10.0, drift_value: -1_000.0, out_of_band: true)
    # Targeted but not held.
    expect(rows["Cash"]).to have_attributes(value: 0.0, current_pct: 0.0, drift_pct: -5.0, out_of_band: false)
    # Held but untargeted counts as a 0% target.
    expect(rows["Crypto"]).to have_attributes(target_pct: 0.0, drift_pct: 5.0, out_of_band: false)
  end

  it "treats a drift exactly on the band edge as inside" do
    hold("Equity", 6_500)
    hold("Fixed Income", 3_500)
    target = AllocationTarget.create!(targets: { "Equity" => 60, "Fixed Income" => 40 }, drift_band_pct: 5)

    expect(described_class.new(target: target).out_of_band_rows).to be_empty
  end
end
