# typed: true

# A named roll-up of accounts across institutions ("Retirement", "Kids'
# 529s"). It is only a set of account ids: views that take an account scope
# (portfolio, performance, net worth) take a group as that set. An account
# may sit in several groups; within one group it counts once.
class AccountGroup < ApplicationRecord
  extend T::Sig

  include HouseholdScoped
  include BumpsHouseholdDataVersion

  NAME_MAX = 60

  # delete_all, not destroy: these are bare join rows, and deleting a group
  # must never reach past them to the accounts.
  has_many :account_group_memberships, dependent: :delete_all
  has_many :accounts, through: :account_group_memberships

  validates :name, presence: true, length: { maximum: NAME_MAX }
  validates :name, uniqueness: { scope: :household_id, case_sensitive: false }

  scope :ordered, -> { order(:position, :created_at) }
end
