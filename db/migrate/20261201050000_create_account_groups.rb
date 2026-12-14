# frozen_string_literal: true

# Named roll-ups across institutions ("Retirement", "Kids' 529s", "Joint").
# A group is a set of accounts: an account may sit in several groups, and a
# group's value is the sum of its distinct members. Memberships cascade from
# both sides, so deleting a group never touches an account and deleting an
# account drops it from its groups.
class CreateAccountGroups < ActiveRecord::Migration[8.1]
  def change
    create_table :account_groups, id: :uuid do |t|
      t.references :household, type: :uuid, null: false, foreign_key: { on_delete: :cascade }
      t.string :name, null: false
      t.integer :position, null: false, default: 0
      t.timestamps
    end
    add_index :account_groups, "household_id, lower(name)", unique: true,
      name: "index_account_groups_on_household_and_lower_name"

    create_table :account_group_memberships, id: :uuid do |t|
      t.references :household, type: :uuid, null: false, foreign_key: { on_delete: :cascade }
      t.references :account_group, type: :uuid, null: false, index: false, foreign_key: { on_delete: :cascade }
      t.references :account, type: :uuid, null: false, foreign_key: { on_delete: :cascade }
      t.timestamps
    end
    add_index :account_group_memberships, %i[account_group_id account_id], unique: true,
      name: "index_account_group_memberships_on_group_and_account"
  end
end
