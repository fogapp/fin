# typed: true

# A household's target asset mix: one row per household, holding the target
# percentage per asset class (the same position_snapshots.asset_class labels
# the allocation widget groups by) and the drift tolerance band. Kept as one
# row so the "targets sum to 100%" rule is a single-record validation and a
# save replaces the whole mix at once.
#
# alerted_classes remembers which classes were outside the band at the last
# drift scan, so allocation.drift_exceeded fires once per excursion rather
# than every day a class stays out.
class CreateAllocationTargets < ActiveRecord::Migration[8.1]
  def change
    create_table :allocation_targets, id: :uuid, default: -> { "gen_random_uuid()" } do |t|
      t.uuid    :household_id,    null: false
      t.jsonb   :targets,         null: false, default: {}
      t.decimal :drift_band_pct,  null: false, default: 5, precision: 6, scale: 2
      t.jsonb   :alerted_classes, null: false, default: []
      t.timestamps
      t.index :household_id, unique: true
    end
    add_foreign_key :allocation_targets, :households, on_delete: :cascade
  end
end
