# frozen_string_literal: true

# Links from a cash transaction to where its paperwork lives in another app
# on the box: the receipt email in a mail app, the record a filing app kept
# of the payment. `app`, `kind` and `external_id` say what is linked; `label`
# and `url` are what a person sees and opens. `source_app` is the app whose
# token left the link (null when a person did), and `source_key` is that
# app's own name for the link, so a repeated create answers the same row.
class CreateTransactionLinks < ActiveRecord::Migration[8.1]
  def change
    create_table :transaction_links, id: :uuid do |t|
      t.references :household, type: :uuid, null: false, foreign_key: { on_delete: :cascade }
      t.references :cash_transaction, type: :uuid, null: false, foreign_key: { on_delete: :cascade }
      t.references :created_by, type: :uuid, foreign_key: { to_table: :users, on_delete: :nullify }
      t.string :app, null: false
      t.string :kind
      t.string :external_id
      t.string :label, null: false
      t.string :url, null: false
      t.string :source_app
      t.string :source_key
      t.timestamps
    end
    # One link per (app that left it, its key) in a household. A person's
    # links have no source_app, and NULLs must collide too, or two racing
    # creates under one key would both land.
    add_index :transaction_links, %i[household_id source_app source_key], unique: true,
      where: "source_key IS NOT NULL", nulls_not_distinct: true,
      name: "index_transaction_links_on_household_source"
  end
end
