# typed: strict

# Account groups (AccountGroup): named roll-ups across institutions. Writes go
# through AccountGroups::Save and AccountGroups::Reorder; the views that take
# a group read it through AccountGroups.account_ids, which turns the group into
# the account-id set their account scoping already understands.
module AccountGroups
  extend T::Sig

  # The account ids an `account_group_id` param stands for: nil when the
  # param is blank (no scope, the whole household), the group's members
  # otherwise. A group of another household, or none at all, raises
  # RecordNotFound through the household-scoped model, which the API turns
  # into a 404. An empty group scopes to nothing, never to everything.
  sig { params(group_id: T.untyped).returns(T.nilable(T::Array[String])) }
  def self.account_ids(group_id)
    return nil if group_id.blank?

    AccountGroup.find(group_id.to_s).account_group_memberships.pluck(:account_id).uniq
  end
end
