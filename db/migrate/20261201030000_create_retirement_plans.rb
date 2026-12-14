# frozen_string_literal: true

# One retirement / FIRE plan per household: the assumptions the Planning
# page's projection runs on. Spending and contribution are nullable on
# purpose — null means "use the trailing twelve months from cashflow", so a
# household that never touches the form keeps following its actual numbers
# instead of a snapshot of them. Rates are stored in percent, as entered.
# Members are [{ name, birth_year }]; a birth year rather than an age, so the
# plan stays right next year without anyone editing it.
class CreateRetirementPlans < ActiveRecord::Migration[8.1]
  def change
    create_table :retirement_plans, id: :uuid do |t|
      t.references :household, type: :uuid, null: false, index: { unique: true },
                               foreign_key: { on_delete: :cascade }
      t.decimal :annual_spending, precision: 14, scale: 2
      t.decimal :annual_contribution, precision: 14, scale: 2
      t.decimal :withdrawal_rate, precision: 5, scale: 2, null: false, default: 4.0
      t.decimal :expected_real_return, precision: 5, scale: 2, null: false, default: 5.0
      t.decimal :return_volatility, precision: 5, scale: 2, null: false, default: 15.0
      t.integer :target_retirement_age, null: false, default: 65
      t.jsonb :members, null: false, default: []
      t.boolean :include_home_equity, null: false, default: false
      t.timestamps
    end
  end
end
