require "rails_helper"

RSpec.describe Planning::RetirementProjection do
  def inputs(**overrides)
    described_class::Inputs.new(**{
      starting_balance:    500_000.0,
      annual_spending:     60_000.0,
      annual_contribution: 40_000.0,
      withdrawal_rate:     0.04,
      real_return:         0.05,
      volatility:          0.15,
      current_age:         40,
      target_age:          55,
      start_year:          2026
    }.merge(overrides))
  end

  def project(**overrides)
    described_class.new(inputs(**overrides)).call
  end

  describe "headline figures" do
    subject(:results) { project[:results] }

    it "puts the FIRE number at spend ÷ withdrawal rate and progress against it" do
      expect(results[:fire_number]).to eq(1_500_000.0)
      expect(results[:progress_percent]).to eq(33.3)
    end

    it "finds the year the deterministic line first reaches the FIRE number" do
      # 500k growing 5% real with 40k a year added crosses 1.5M in year 12.
      expect(results).to include(years_to_fi: 12, fi_year: 2038, fi_age: 52)
    end

    it "discounts the FIRE number to today for coast FIRE" do
      expect(results[:coast_fire_number]).to be_within(0.01).of(1_500_000 / (1.05**15))
      expect(results[:coast_fire_reached]).to be(false)
      expect(project(starting_balance: 750_000.0)[:results][:coast_fire_reached]).to be(true)
    end

    it "pins the seeded probability of being at the FIRE number by the target age" do
      expect(results).to include(probability_year: 2041, years_to_target: 15, horizon_years: 15, paths: 1_000)
      expect(results[:success_probability]).to eq(73.4)
    end
  end

  describe "the series" do
    it "runs year by year from today to the target age, in whole dollars" do
      series = project[:series]
      expect(series.size).to eq(16)
      expect(series.first).to eq(year: 2026, age: 40, deterministic: 500_000, p10: 500_000, p50: 500_000, p90: 500_000)
      expect(series.second).to include(year: 2027, age: 41, deterministic: 565_000)
      expect(series.last).to include(year: 2041, age: 55)
    end

    it "keeps the median band close to the deterministic line" do
      last = project[:series].last
      expect(last[:p50]).to be_within(0.1 * last[:deterministic]).of(last[:deterministic])
      expect(last[:p10]).to be < last[:p50]
      expect(last[:p90]).to be > last[:p50]
    end
  end

  it "says nothing age-based without a member, and charts a fixed horizon" do
    results = project(current_age: nil)[:results]
    expect(results).to include(fi_age: nil, coast_fire_number: nil, coast_fire_reached: nil,
                               years_to_target: nil, horizon_years: described_class::DEFAULT_HORIZON,
                               probability_year: 2026 + described_class::DEFAULT_HORIZON)
    expect(results[:fire_number]).to eq(1_500_000.0)
  end

  it "charts at least MIN_HORIZON years even when the target age is close" do
    projection = project(current_age: 52)
    expect(projection[:results]).to include(years_to_target: 3, horizon_years: described_class::MIN_HORIZON,
                                            probability_year: 2029)
    expect(projection[:series].size).to eq(described_class::MIN_HORIZON + 1)
  end

  it "reports an already-reached FIRE number as zero years away" do
    results = project(starting_balance: 2_000_000.0)[:results]
    expect(results).to include(years_to_fi: 0, fi_year: 2026, progress_percent: 133.3)
  end

  it "gives no FIRE number without spending to fund" do
    results = project(annual_spending: 0.0)[:results]
    expect(results).to include(fire_number: nil, progress_percent: nil, years_to_fi: nil, success_probability: nil)
  end

  it "gives no FI year when the plan never gets there" do
    results = project(starting_balance: 0.0, annual_contribution: 0.0)[:results]
    expect(results[:years_to_fi]).to be_nil
  end
end
