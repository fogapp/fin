require "rails_helper"

RSpec.describe InstrumentDataLink do
  let(:link) do
    described_class.create!(security: create(:security), capability: MarketData::Capability::Candles,
                            provider: MarketData::Provider::Tiingo)
  end

  it "disables itself after repeated permanent failures" do
    (described_class::DISABLE_AFTER - 1).times { link.record_failure!("Ticker not found", permanent: true) }
    expect(link.disabled).to be(false)

    link.record_failure!("Ticker not found", permanent: true)
    expect(link.disabled).to be(true)
  end

  it "stays enabled through any number of transient failures" do
    10.times { link.record_failure!("timeout") }

    expect(link).to have_attributes(disabled: false, consecutive_failures: 10)
  end

  it "comes back with reset_health!" do
    described_class::DISABLE_AFTER.times { link.record_failure!("Ticker not found", permanent: true) }

    link.reset_health!

    expect(link).to have_attributes(disabled: false, consecutive_failures: 0, last_error: nil)
    expect(link.in_backoff?).to be(false)
  end
end
