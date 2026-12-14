require "rails_helper"

RSpec.describe Api::WarmResponseCacheJob do
  around do |example|
    original = Rails.cache
    Rails.cache = ActiveSupport::Cache::MemoryStore.new
    example.run
  ensure
    Rails.cache = original
  end

  def dashboard_cached?(household)
    Current.set(household: household) do
      Time.use_zone(InstanceSetting.time_zone) do
        Api::ResponseCache.cached?(
          Api::ResponseCache.key("dashboard", {}, params: Api::V1::DashboardController::DASHBOARD_PARAMS)
        )
      end
    end
  end

  it "warms every household" do
    other = Household.create!(name: "Other")

    described_class.perform_now

    expect(dashboard_cached?(Current.household)).to be(true)
    expect(dashboard_cached?(other)).to be(true)
  end

  it "carries on past a household that fails" do
    other = Household.create!(name: "Other")
    first = Household.order(:id).first
    allow(Api::ResponseCacheWarmer).to receive(:call).and_wrap_original do |original|
      raise "boom" if Current.household == first

      original.call
    end

    described_class.perform_now

    expect([ Current.household, other ].reject { |h| h == first }).to all(satisfy { |h| dashboard_cached?(h) })
  end

  it "runs on a queue a worker claims" do
    queues = YAML.safe_load(ERB.new(Rails.root.join("config/queue.yml").read).result, aliases: true)
                 .dig("production", "workers").flat_map { |w| w["queues"] }

    expect(queues).to include(described_class.new.queue_name)
  end
end
