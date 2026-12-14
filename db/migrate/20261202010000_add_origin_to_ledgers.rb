# frozen_string_literal: true

# Which integration wrote a ledger row: "plaid", "file" (an import),
# "coinbase", "onchain", "system" (a balancing row Fin books itself) or
# "manual" (entered by hand or over the API — the default).
#
# Idempotency used to rest on source_row_hash alone, which says nothing about
# where a row came from. Knowing the origin lets a file import stay out of
# the dates a bank connection already supplies for the same account, and lets
# the duplicate audit say which feed doubled up (LedgerOrigin).
#
# Existing rows are labelled from the shape of their source_row_hash, which
# every writer has always chosen distinctly: imports store a SHA-256, the
# on-chain sync and Fin's own balancing rows a prefixed key, Plaid and
# Coinbase the provider's id.
class AddOriginToLedgers < ActiveRecord::Migration[8.1]
  SHA256 = "'^[0-9a-f]{64}$'"
  PLAID_ACCOUNTS = "(SELECT account_id FROM plaid_accounts WHERE account_id IS NOT NULL)"

  def up
    add_column :cash_transactions, :origin, :string, null: false, default: "manual"
    add_column :investment_transactions, :origin, :string, null: false, default: "manual"

    execute <<~SQL.squish
      UPDATE cash_transactions SET origin = CASE
        WHEN source_row_hash LIKE 'manual\\_adjustment\\_%' THEN 'system'
        WHEN source_row_hash ~ #{SHA256} THEN 'file'
        WHEN account_id IN #{PLAID_ACCOUNTS} THEN 'plaid'
        ELSE 'manual' END
    SQL

    execute <<~SQL.squish
      UPDATE investment_transactions SET origin = CASE
        WHEN source_row_hash LIKE 'alchemy\\_gas\\_sweep:%' OR source_row_hash LIKE 'reconcile\\_accept:%' THEN 'system'
        WHEN source_row_hash LIKE 'alchemy\\_transfer:%' THEN 'onchain'
        WHEN source_row_hash ~ #{SHA256} THEN 'file'
        WHEN account_id IN (SELECT a.id FROM accounts a JOIN brokers b ON b.id = a.broker_id WHERE b.name = 'Coinbase') THEN 'coinbase'
        WHEN account_id IN #{PLAID_ACCOUNTS} THEN 'plaid'
        ELSE 'manual' END
    SQL

    add_index :cash_transactions, %i[account_id origin transaction_date], name: "index_cash_transactions_on_account_origin_date"
    add_index :investment_transactions, %i[account_id origin trade_date], name: "index_investment_transactions_on_account_origin_date"
  end

  def down
    remove_column :cash_transactions, :origin
    remove_column :investment_transactions, :origin
  end
end
