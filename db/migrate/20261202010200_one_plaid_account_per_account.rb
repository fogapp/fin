# frozen_string_literal: true

# An account takes transactions from at most one bank connection. Two Plaid
# accounts feeding one ledger account deliver every transaction twice, under
# ids that never match. The link flow refuses this (PlaidAccount); the index
# makes it impossible.
#
# Where two already share an account, the earlier link stays and the later
# ones are unlinked (the sync ignores an unlinked Plaid account), so the
# release can't fail on existing data. They can be linked again by hand.
class OnePlaidAccountPerAccount < ActiveRecord::Migration[8.1]
  def up
    execute <<~SQL.squish
      UPDATE plaid_accounts SET account_id = NULL
      WHERE account_id IS NOT NULL AND id NOT IN (
        SELECT DISTINCT ON (account_id) id FROM plaid_accounts
        WHERE account_id IS NOT NULL ORDER BY account_id, created_at, id
      )
    SQL

    remove_index :plaid_accounts, :account_id, if_exists: true
    add_index :plaid_accounts, :account_id, unique: true, where: "account_id IS NOT NULL"
  end

  def down
    remove_index :plaid_accounts, :account_id, if_exists: true
    add_index :plaid_accounts, :account_id
  end
end
