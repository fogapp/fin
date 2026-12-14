# frozen_string_literal: true

# Two things the change feed (GET /api/v1/cash_transactions/changes) needs.
#
# `pending`: Plaid delivers a card charge while it is still pending and Fin
# has always stored it, but nothing said so. Rows from before this column
# read as posted, which most of them are.
#
# The index: the feed pages a household's rows by (updated_at, id).
class AddPendingAndFeedIndexToCashTransactions < ActiveRecord::Migration[8.1]
  def change
    add_column :cash_transactions, :pending, :boolean, null: false, default: false
    add_index :cash_transactions, %i[household_id updated_at id], name: "index_cash_transactions_on_household_and_updated"
  end
end
