# typed: true

module Goals
  # Hourly sweep: checks every household's savings goals against today's
  # balances and publishes goal.reached for any that crossed their target
  # (Goals::ReachedCheck). Balances change under goals without touching them
  # — a sync, a manual balance edit, a market move — so a sweep is the only
  # way to notice.
  class ReachedScanJob < ApplicationJob
    queue_as :default

    sig { void }
    def perform
      household_ids = ::SavingsGoal.unscoped.distinct.pluck(:household_id)

      each_household(scope: Household.where(id: household_ids)) do
        Goals::ReachedCheck.call(::SavingsGoal.includes(goal_accounts: :account).to_a)
      end
    end
  end
end
