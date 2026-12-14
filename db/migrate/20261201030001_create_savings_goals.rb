# frozen_string_literal: true

# Savings goals: a named target funded by real accounts. Each linked account
# counts in full, up to a fixed amount ("$10k of the HYSA"), or as a share of
# its balance, so one account can fund several goals. `reached_at` is the
# edge stamp for the goal.reached workflow event — set when progress first
# crosses the target, cleared if it falls back below.
class CreateSavingsGoals < ActiveRecord::Migration[8.1]
  def change
    create_table :savings_goals, id: :uuid do |t|
      t.references :household, type: :uuid, null: false, foreign_key: { on_delete: :cascade }
      t.string :name, null: false
      t.decimal :target_amount, precision: 14, scale: 2, null: false
      t.date :target_date
      t.datetime :reached_at
      t.timestamps
    end

    create_table :savings_goal_accounts, id: :uuid do |t|
      t.references :household, type: :uuid, null: false, foreign_key: { on_delete: :cascade }
      t.references :savings_goal, type: :uuid, null: false, index: false, foreign_key: { on_delete: :cascade }
      t.references :account, type: :uuid, null: false, foreign_key: { on_delete: :cascade }
      t.string :allocation, null: false, default: "full" # full fixed share
      t.decimal :fixed_amount, precision: 14, scale: 2
      t.decimal :share_percent, precision: 5, scale: 2
      t.timestamps
      t.index %i[savings_goal_id account_id], unique: true
    end
  end
end
