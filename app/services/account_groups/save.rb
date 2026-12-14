# typed: strict

module AccountGroups
  # Creates or updates a group: its name, and when `account_ids` is given,
  # its whole membership (the list replaces the old one). Account ids resolve
  # through the household-scoped Account model, so another household's
  # account is a RecordNotFound rather than a stored reference. A new group
  # goes to the end of the household's order.
  class Save
    extend T::Sig

    sig do
      params(group: AccountGroup, name: T.nilable(String), account_ids: T.nilable(T::Array[String]))
        .returns(AccountGroup)
    end
    def self.call(group, name: nil, account_ids: nil)
      AccountGroup.transaction do
        group.name = name.strip if name
        group.position = next_position if group.new_record?
        group.save!
        replace_members(group, account_ids) unless account_ids.nil?
      end
      group
    end

    sig { returns(Integer) }
    def self.next_position
      (AccountGroup.maximum(:position) || -1) + 1
    end
    private_class_method :next_position

    sig { params(group: AccountGroup, account_ids: T::Array[String]).void }
    def self.replace_members(group, account_ids)
      wanted  = Account.where(id: account_ids.uniq).pluck(:id)
      missing = account_ids.uniq - wanted
      raise ActiveRecord::RecordNotFound, "Couldn't find Account with id #{missing.first}" if missing.any?

      current = group.account_group_memberships.pluck(:account_id)
      group.account_group_memberships.where(account_id: current - wanted).destroy_all
      (wanted - current).each { |id| group.account_group_memberships.create!(account_id: id) }
    end
    private_class_method :replace_members
  end
end
