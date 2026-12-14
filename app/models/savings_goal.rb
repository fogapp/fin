# typed: true

# A named savings target funded by real accounts (SavingsGoalAccount says
# how much of each counts). Progress, contribution rate and status are
# computed, never stored — see Goals::Progress. `reached_at` only remembers
# that goal.reached has fired for the current crossing (Goals::ReachedCheck).
class SavingsGoal < ApplicationRecord
  extend T::Sig

  include HouseholdScoped
  include BumpsHouseholdDataVersion

  has_many :goal_accounts, class_name: "SavingsGoalAccount", inverse_of: :savings_goal,
                           dependent: :delete_all, autosave: true

  validates :name, presence: true, length: { maximum: 120 }
  validates :target_amount, numericality: { greater_than: 0, less_than: 1_000_000_000_000 }
  validate :accounts_listed_once

  private

  def accounts_listed_once
    ids = goal_accounts.reject(&:marked_for_destruction?).map(&:account_id)
    errors.add(:base, "Link at least one account to fund the goal") if ids.empty?
    errors.add(:base, "An account can only be linked to a goal once") if ids.uniq.size != ids.size
  end
end
