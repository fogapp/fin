require "rails_helper"

RSpec.describe Planning::MonteCarlo do
  def run(**overrides)
    described_class.new(**{ start: 100_000.0, contribution: 10_000.0, mean: 0.05, stdev: 0.15, years: 20 }.merge(overrides)).run
  end

  it "is reproducible: the fixed seed gives identical bands on every run" do
    first  = run
    second = run

    expect(first.balances).to eq(second.balances)
    expect(first.percentile(50).last).to eq(second.percentile(50).last)
  end

  it "pins the seeded result, so a change to the draw sequence is a deliberate one" do
    result = run
    expect(result.paths).to eq(1_000)
    expect(result.seed).to eq(described_class::SEED)
    expect(result.percentile(10).last.round).to eq(333_146)
    expect(result.percentile(50).last.round).to eq(632_399)
    expect(result.percentile(90).last.round).to eq(1_183_865)
  end

  it "starts every path at the starting balance and orders the bands" do
    result = run
    expect(result.balances.first).to all(eq(100_000.0))
    p10, p50, p90 = result.percentile(10), result.percentile(50), result.percentile(90)
    p10.zip(p50, p90).each { |lo, mid, hi| expect(lo).to be <= mid; expect(mid).to be <= hi }
  end

  it "with no volatility, every path is the deterministic compound line" do
    result = run(stdev: 0.0, years: 3)
    expected = [ 100_000.0, 115_000.0, 130_750.0, 147_287.5 ]
    result.percentile(50).zip(expected).each { |got, want| expect(got).to be_within(0.01).of(want) }
    expect(result.percentile(10)).to eq(result.percentile(90))
  end

  it "draws around the arithmetic mean that compounds to the stated rate, so the median tracks it" do
    # No contributions: the median of 1,000 lognormal-ish paths should sit
    # near 100k × 1.05^30 ≈ 432k, not near the ~3.9% a naive mean would give (~315k).
    median = run(contribution: 0.0, years: 30).percentile(50).last
    expect(median).to be_within(0.12 * 432_194).of(432_194)
  end

  it "never lets a balance go negative" do
    result = run(start: 1_000.0, contribution: -5_000.0, years: 5)
    expect(result.balances.flatten).to all(be >= 0.0)
  end

  it "reports the share of paths at or above an amount" do
    result = run(stdev: 0.0, years: 1)
    expect(result.share_at_or_above(1, 115_000.0)).to eq(1.0)
    expect(result.share_at_or_above(1, 115_000.01)).to eq(0.0)
  end

  describe ".percentile" do
    it "interpolates between ranks" do
      expect(described_class.percentile([ 1.0, 2.0, 3.0, 4.0, 5.0 ], 50)).to eq(3.0)
      expect(described_class.percentile([ 0.0, 10.0 ], 25)).to eq(2.5)
      expect(described_class.percentile([], 50)).to eq(0.0)
    end
  end
end
