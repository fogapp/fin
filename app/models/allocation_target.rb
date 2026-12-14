# typed: true

# The household's target asset mix (one row per household): a target
# percentage per asset class and the drift tolerance band. Asset classes are
# the labels the allocation widget, dashboard and portfolio already group
# position snapshots by (`position_snapshots.asset_class`, blank → "Other"),
# so there is no second taxonomy to keep in step — see Allocation::Drift.
class AllocationTarget < ApplicationRecord
  extend T::Sig

  include HouseholdScoped

  DEFAULT_DRIFT_BAND_PCT = 5
  # Rounding slack for "sums to 100": percentages typed with two decimals
  # (33.33 × 3) must still save.
  SUM_TOLERANCE = 0.05
  # A plain decimal, as a form or query string carries one.
  NUMBER = /\A\s*-?\d+(\.\d+)?\s*\z/

  validates :household_id, uniqueness: true
  validates :drift_band_pct, numericality: { greater_than: 0, less_than_or_equal_to: 50 }
  validate :targets_shape
  validate :targets_sum_to_one_hundred

  normalizes :targets, with: ->(t) { normalize_targets(t) }

  # {"Equity" => 60.0, ...}, keys stripped, blank keys dropped, numbers (or
  # numeric strings) as floats; anything else is kept as given for the
  # validation to reject. Zero targets are kept: "0% crypto" is a target,
  # and it makes any crypto holding count as drift.
  sig { params(raw: T.untyped).returns(T::Hash[String, T.untyped]) }
  def self.normalize_targets(raw)
    hash = raw.respond_to?(:to_h) ? raw.to_h : {}
    hash.each_with_object({}) do |(k, v), out|
      key = k.to_s.strip
      next if key.empty?

      out[key] = v.is_a?(Numeric) || v.to_s.match?(NUMBER) ? v.to_s.to_f : v
    end
  end

  # Target percentage per class, as floats.
  sig { returns(T::Hash[String, Float]) }
  def target_map
    (targets || {}).transform_values(&:to_f)
  end

  sig { returns(Float) }
  def band
    drift_band_pct.to_f
  end

  private

  def targets_shape
    unless targets.is_a?(Hash) && targets.any?
      errors.add(:targets, "must name at least one asset class")
      return
    end

    targets.each do |klass, pct|
      next if pct.is_a?(Numeric) && pct >= 0 && pct <= 100

      errors.add(:targets, "for #{klass} must be a percentage between 0 and 100")
    end
  end

  def targets_sum_to_one_hundred
    return unless targets.is_a?(Hash) && targets.any? && targets.values.all?(Numeric)

    sum = targets.values.sum.to_f
    return if (sum - 100.0).abs <= SUM_TOLERANCE

    errors.add(:targets, "must add up to 100% (they add up to #{sum.round(2)}%)")
  end
end
