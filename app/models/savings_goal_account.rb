# typed: true

# One account funding a savings goal, and how much of it counts:
#
#   full  — the whole balance ("the HYSA is the emergency fund")
#   fixed — up to fixed_amount of the balance ("$10k of the HYSA")
#   share — share_percent of the balance ("half the brokerage")
class SavingsGoalAccount < ApplicationRecord
  extend T::Sig

  include HouseholdScoped
  include BumpsHouseholdDataVersion

  class Allocation < T::Enum
    extend T::Sig

    include ApplicationEnum

    enums do
      Full = new("full")
      Fixed = new("fixed")
      Share = new("share")
    end
  end

  typed_enum :allocation, Allocation

  belongs_to :savings_goal, inverse_of: :goal_accounts
  belongs_to :account

  validates :fixed_amount, numericality: { greater_than: 0 }, if: :fixed?
  validates :share_percent, numericality: { greater_than: 0, less_than_or_equal_to: 100 }, if: :share?
  validate :account_is_tracked

  sig { returns(T::Boolean) }
  def fixed? = allocation == Allocation::Fixed

  sig { returns(T::Boolean) }
  def share? = allocation == Allocation::Share

  # The part of `balance` this link counts toward the goal. A negative
  # balance counts as nothing: a goal is never "funded" by a debt.
  sig { params(balance: Float).returns(Float) }
  def counted(balance)
    positive = [ balance, 0.0 ].max
    case allocation
    when Allocation::Fixed then [ positive, fixed_amount.to_f ].min
    when Allocation::Share then positive * share_percent.to_f / 100.0
    else positive
    end
  end

  # How much of a transfer into (or out of) this account moves the goal. A
  # share counts its share; a fixed earmark counts in full while it is still
  # filling, and not at all once the account holds the whole amount — money
  # beyond the earmark isn't the goal's.
  sig { params(balance: Float).returns(Float) }
  def contribution_weight(balance)
    case allocation
    when Allocation::Fixed then balance < fixed_amount.to_f ? 1.0 : 0.0
    when Allocation::Share then share_percent.to_f / 100.0
    else 1.0
    end
  end

  private

  # External accounts are transfer counterparties with no balance — linking
  # one would count as nothing forever.
  def account_is_tracked
    errors.add(:account, "must be a tracked account, not an external one") if account&.external?
  end
end
