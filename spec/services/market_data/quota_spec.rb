require "rails_helper"

RSpec.describe MarketData::Quota do
  let(:tiingo) { MarketData::Provider::Tiingo }
  let(:now)    { Time.utc(2026, 11, 20, 13, 10) }

  around do |example|
    described_class.store = ActiveSupport::Cache::MemoryStore.new
    example.run
  ensure
    described_class.store = nil
  end

  it "counts requests per window and reports what is left in the tightest one" do
    3.times { described_class.record(tiingo, now: now) }

    expect(described_class.used(tiingo, :hour, now: now)).to eq(3)
    expect(described_class.used(tiingo, :day, now: now)).to eq(3)
    expect(described_class.remaining(tiingo, now: now)).to eq(47)
    expect(described_class.available(tiingo, reserve: 12, now: now)).to eq(35)
  end

  it "starts a fresh hour with a fresh hourly count but the same daily one" do
    50.times { described_class.record(tiingo, now: now) }
    expect(described_class.remaining(tiingo, now: now)).to eq(0)

    later = now + 1.hour
    expect(described_class.used(tiingo, :hour, now: later)).to eq(0)
    expect(described_class.remaining(tiingo, now: later)).to eq(50)
    expect(described_class.used(tiingo, :day, now: later)).to eq(50)
  end

  it "blocks a provider that said 429 until the top of the hour" do
    until_time = described_class.block!(tiingo, now: now)

    expect(until_time).to eq(Time.utc(2026, 11, 20, 14, 1))
    expect(described_class.blocked?(tiingo, now: now)).to be(true)
    expect(described_class.remaining(tiingo, now: now)).to eq(0)
    expect(described_class.blocked?(tiingo, now: until_time + 1)).to be(false)
  end

  it "treats a provider with no configured limit as unlimited unless blocked" do
    gecko = MarketData::Provider::CoinGecko

    expect(described_class.remaining(gecko, now: now)).to eq(described_class::UNLIMITED)
    described_class.block!(gecko, now: now)
    expect(described_class.remaining(gecko, now: now)).to eq(0)
    expect(described_class.blocked?(gecko, now: now + 2.minutes)).to be(false)
  end

  it "takes plan limits from the environment" do
    stub_const("ENV", ENV.to_h.merge("TIINGO_REQUESTS_PER_HOUR" => "10000"))

    expect(described_class.limits(tiingo)).to include(hour: 10_000, day: 1000)
  end

  it "reports usage for the health panel" do
    described_class.record(tiingo, now: now)
    described_class.block!(MarketData::Provider::AlphaVantage, now: now)

    usage = described_class.usage(now: now).index_by { |row| row[:provider] }

    expect(usage["tiingo"][:windows]).to include({ window: "hour", used: 1, limit: 50 })
    expect(usage["alpha_vantage"][:blocked_until]).to be_present
  end
end
