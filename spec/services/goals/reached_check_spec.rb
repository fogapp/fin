require "rails_helper"

RSpec.describe Goals::ReachedCheck do
  let(:hysa) { create(:account, name: "HYSA", account_type: "Savings", balance: 12_000) }
  let(:goal) do
    SavingsGoal.new(name: "Emergency fund", target_amount: 10_000).tap do |g|
      g.goal_accounts.build(account: hysa)
      g.save!
    end
  end

  before do
    create(:workflow, trigger_type: "goal.reached")
    Workflows::Events.reset_cache
  end

  it "publishes goal.reached once when progress crosses the target, and stamps the goal" do
    expect { described_class.call([ goal ]) }.to have_enqueued_job(Workflows::DispatchJob).with(
      "goal.reached", Current.household.id.to_s, "SavingsGoal", goal.id.to_s,
      hash_including("name" => "Emergency fund", "target_amount" => 10_000.0, "current_amount" => 12_000.0)
    )
    expect(goal.reload.reached_at).to be_present

    expect { described_class.call([ goal ]) }.not_to have_enqueued_job(Workflows::DispatchJob)
  end

  it "stays quiet below the target" do
    hysa.update!(balance: 9_000)
    expect { described_class.call([ goal ]) }.not_to have_enqueued_job(Workflows::DispatchJob)
    expect(goal.reload.reached_at).to be_nil
  end

  it "clears the stamp when the balance falls back, so the next crossing fires again" do
    described_class.call([ goal ])
    hysa.update!(balance: 4_000)
    described_class.call([ goal.reload ])
    expect(goal.reload.reached_at).to be_nil

    hysa.update!(balance: 15_000)
    expect { described_class.call([ goal.reload ]) }.to have_enqueued_job(Workflows::DispatchJob)
  end

  describe Goals::ReachedScanJob do
    it "checks every household's goals" do
      goal
      expect { described_class.perform_now }.to have_enqueued_job(Workflows::DispatchJob)
        .with("goal.reached", anything, "SavingsGoal", goal.id.to_s, anything)
    end
  end
end
