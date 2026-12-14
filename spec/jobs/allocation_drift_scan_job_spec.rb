require "rails_helper"

RSpec.describe AllocationDriftScanJob, type: :job do
  let(:account) { create(:account) }
  let!(:equity) { create(:position_snapshot, account: account, asset_class: "Equity", market_value: 7_000) }
  let!(:bonds)  { create(:position_snapshot, account: account, asset_class: "Fixed Income", market_value: 3_000) }

  before do
    create(:workflow, trigger_type: "allocation.drift_exceeded")
    Workflows::Events.reset_cache
  end

  def dispatches
    ActiveJob::Base.queue_adapter.enqueued_jobs
      .select { |j| j["job_class"] == "Workflows::DispatchJob" }
      .map { |j| j["arguments"] }
  end

  it "publishes allocation.drift_exceeded once per class that leaves the band" do
    AllocationTarget.create!(targets: { "Equity" => 60, "Fixed Income" => 40 })

    expect { described_class.perform_now }.to have_enqueued_job(Workflows::DispatchJob).with(
      "allocation.drift_exceeded", Current.household.id.to_s, "Household", Current.household.id.to_s,
      hash_including("asset_class" => "Equity", "drift_pct" => 10.0, "direction" => "over", "drift_band_pct" => 5.0)
    )
    expect(dispatches.map { |args| args[4]["asset_class"] }).to contain_exactly("Equity", "Fixed Income")
    expect(AllocationTarget.first.alerted_classes).to eq([ "Equity", "Fixed Income" ])

    # Still out the next day: no repeat.
    expect { described_class.perform_now }.not_to have_enqueued_job(Workflows::DispatchJob)

    # Back inside the band, then out again: fires again.
    equity.update!(market_value: 6_000)
    bonds.update!(market_value: 4_000)
    described_class.perform_now
    expect(AllocationTarget.first.alerted_classes).to eq([])

    equity.update!(market_value: 8_000)
    expect { described_class.perform_now }.to have_enqueued_job(Workflows::DispatchJob).twice
  end

  it "skips households without targets" do
    expect { described_class.perform_now }.not_to have_enqueued_job(Workflows::DispatchJob)
  end
end
