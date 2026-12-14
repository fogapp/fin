# typed: true

# One account in one AccountGroup. Both ends are household-scoped, so
# HouseholdScoped's reference check keeps a group from naming another
# household's account.
class AccountGroupMembership < ApplicationRecord
  extend T::Sig

  include HouseholdScoped
  include BumpsHouseholdDataVersion

  belongs_to :account_group
  belongs_to :account

  validates :account_id, uniqueness: { scope: :account_group_id }
end
