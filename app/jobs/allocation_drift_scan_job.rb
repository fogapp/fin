# typed: true

# Daily allocation check: for every household with targets, publishes
# allocation.drift_exceeded for each asset class that has newly drifted
# outside its band (Allocation::DriftScan). Runs after the overnight market
# sync and the 6:45am metrics refresh, so drift is measured on fresh prices.
class AllocationDriftScanJob < ApplicationJob
  extend T::Sig

  queue_as :default

  sig { void }
  def perform
    each_household(scope: Household.where(id: AllocationTarget.unscoped.select(:household_id))) do |household|
      target = AllocationTarget.find_by(household_id: household.id)
      next if target.nil?

      Allocation::DriftScan.new(target: target).events.each do |event, payload|
        Workflows::Events.publish(event, subject: household, payload: payload)
      end
    end
  end
end
