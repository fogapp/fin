require "rails_helper"

RSpec.describe MarketPriceSyncJob, type: :job do
  def result(**counts)
    MarketData::Scheduler::Result.new(synced: 0, failed: 0, fresh: 0, backoff: 0, deferred: 0, disabled: 0, **counts)
  end

  def stub_run(result)
    scheduler = instance_double(MarketData::Scheduler, run: result)
    allow(MarketData::Scheduler).to receive(:new).and_return(scheduler)
    scheduler
  end

  it "runs the market data scheduler and records the outcome per household" do
    scheduler = stub_run(result(synced: 3, backoff: 1, deferred: 2, fresh: 9))

    described_class.perform_now

    expect(scheduler).to have_received(:run)
    entry = ActivityEntry.where(source: "market_prices").sole
    expect(entry.summary).to match(/3 instruments, 1 in backoff, 2 waiting on the provider's hourly allowance/)
    expect(entry.payload).to include("synced" => 3, "skipped" => 3, "backoff" => 1, "deferred" => 2, "fresh" => 9)
  end

  it "records a warning when instruments fail" do
    stub_run(result(synced: 1, failed: 2))

    described_class.perform_now

    expect(ActivityEntry.where(source: "market_prices").sole.severity).to eq(Severity::Warning)
  end

  it "records nothing when every instrument was already fresh — the job runs hourly" do
    stub_run(result(fresh: 40, disabled: 3))

    described_class.perform_now

    expect(ActivityEntry.where(source: "market_prices")).to be_empty
  end
end
