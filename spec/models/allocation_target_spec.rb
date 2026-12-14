require "rails_helper"

RSpec.describe AllocationTarget do
  it "saves a mix that adds up to 100%, allowing two-decimal rounding" do
    expect(described_class.new(targets: { "Equity" => 60, "Fixed Income" => 40 })).to be_valid
    expect(described_class.new(targets: { "A" => 33.33, "B" => 33.33, "C" => 33.33 })).to be_valid
  end

  it "rejects a mix that doesn't add up to 100%" do
    target = described_class.new(targets: { "Equity" => 60, "Fixed Income" => 30 })
    expect(target).not_to be_valid
    expect(target.errors.full_messages.join).to include("must add up to 100% (they add up to 90.0%)")
  end

  it "rejects an empty mix, a negative or non-numeric target, and an unreasonable band" do
    expect(described_class.new(targets: {})).not_to be_valid
    expect(described_class.new(targets: { "Equity" => 110, "Cash" => -10 })).not_to be_valid
    expect(described_class.new(targets: { "Equity" => "lots" })).not_to be_valid
    expect(described_class.new(targets: { "Equity" => 100 }, drift_band_pct: 0)).not_to be_valid
  end

  it "normalizes class names and numeric strings, defaulting the band to 5 points" do
    target = described_class.create!(targets: { " Equity " => "70", "Cash" => 30, "" => 0 })
    expect(target.target_map).to eq("Equity" => 70.0, "Cash" => 30.0)
    expect(target.band).to eq(5.0)
  end

  it "allows one mix per household" do
    described_class.create!(targets: { "Equity" => 100 })
    expect(described_class.new(targets: { "Equity" => 100 })).not_to be_valid
  end
end
