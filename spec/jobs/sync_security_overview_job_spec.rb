require "rails_helper"

# Trigger Zeitwerk autoload of app/services/alpha_vantage/client.rb so the
# inner error constants are defined even when we stub the syncer.
AlphaVantage::Client

RSpec.describe SyncSecurityOverviewJob, type: :job do
  let(:syncer) { instance_double(SecurityOverviewSyncer, call: true) }

  before { allow(SecurityOverviewSyncer).to receive(:new).and_return(syncer) }

  it "calls SecurityOverviewSyncer for a non-crypto security" do
    sec = create(:security, ticker: "AAPL", security_type: "Common Stock")
    described_class.perform_now(sec.id)
    expect(SecurityOverviewSyncer).to have_received(:new).with(sec)
    expect(syncer).to have_received(:call)
  end

  it "skips crypto securities without calling the syncer" do
    sec = create(:security, ticker: "BTC", security_type: "Crypto")
    described_class.perform_now(sec.id)
    expect(SecurityOverviewSyncer).not_to have_received(:new)
  end

  it "warns and returns when AlphaVantage::MissingKeyError is raised" do
    sec = create(:security, ticker: "AAPL")
    allow(syncer).to receive(:call).and_raise(AlphaVantage::MissingKeyError, "no key")

    expect(Rails.logger).to receive(:warn).with(/skipping #{sec.id}: no key/)
    expect { described_class.perform_now(sec.id) }.not_to raise_error
  end

  it "re-enqueues with a 60s wait when rate-limited" do
    sec = create(:security, ticker: "AAPL")
    allow(syncer).to receive(:call).and_raise(AlphaVantage::RateLimitError, "rate limit")

    expect {
      described_class.perform_now(sec.id)
    }.to have_enqueued_job(described_class).with(sec.id).at(a_value_within(5.seconds).of(60.seconds.from_now))
  end

  it "logs an error and returns on generic AlphaVantage::Error" do
    sec = create(:security, ticker: "AAPL")
    allow(syncer).to receive(:call).and_raise(AlphaVantage::Error, "boom")

    expect(Rails.logger).to receive(:error).with(/#{sec.id} failed: boom/)
    expect { described_class.perform_now(sec.id) }.not_to raise_error
  end

  describe "the daily sweep (no security id)" do
    before { allow(AlphaVantage).to receive(:configured?).and_return(true) }

    it "fills in missing overviews and renews the oldest, a few per run, for tracked equities" do
      missing = create(:security, ticker: "AAPL", instrument_class: "equity", watched: true)
      stale   = create(:security, ticker: "MSFT", instrument_class: "equity", watched: true)
      fresh   = create(:security, ticker: "NVDA", instrument_class: "equity", watched: true)
      coin    = create(:security, ticker: "BTC", instrument_class: "crypto", watched: true)
      _dormant = create(:security, ticker: "GONE", instrument_class: "equity")
      SecurityOverview.create!(security: stale, fetched_at: 45.days.ago)
      SecurityOverview.create!(security: fresh, fetched_at: 2.days.ago)

      described_class.perform_now

      expect(SecurityOverviewSyncer).to have_received(:new).with(missing)
      expect(SecurityOverviewSyncer).to have_received(:new).with(stale)
      expect(SecurityOverviewSyncer).not_to have_received(:new).with(fresh)
      expect(SecurityOverviewSyncer).not_to have_received(:new).with(coin)
      expect(SecurityOverviewSyncer).to have_received(:new).twice
    end

    it "stops at the first rate limit" do
      2.times { |i| create(:security, ticker: "EQ#{i}", instrument_class: "equity", watched: true) }
      allow(syncer).to receive(:call).and_raise(AlphaVantage::RateLimitError, "25 a day")

      expect { described_class.perform_now }.not_to raise_error
      expect(syncer).to have_received(:call).once
    end

    it "does nothing without an Alpha Vantage key" do
      allow(AlphaVantage).to receive(:configured?).and_return(false)
      create(:security, ticker: "AAPL", instrument_class: "equity", watched: true)

      described_class.perform_now

      expect(SecurityOverviewSyncer).not_to have_received(:new)
    end
  end
end
