# typed: strict

module Allocation
  # Which asset classes have newly drifted outside the household's band
  # since the last scan. A class fires allocation.drift_exceeded once when it
  # leaves the band and again only after it has come back inside, so a class
  # that stays out for a month notifies once, not thirty times — the same
  # rising-edge rule Workflows::Monitor applies to monitor workflows, kept on
  # AllocationTarget#alerted_classes because the subject is a class, not a
  # record.
  #
  # Returns events rather than publishing them; AllocationDriftScanJob
  # publishes (the Tax::VigilanceScan split).
  class DriftScan
    extend T::Sig

    Event = T.type_alias { [ String, T::Hash[String, T.untyped] ] }

    EVENT = "allocation.drift_exceeded"

    sig { params(target: AllocationTarget, drift: T.nilable(Drift)).void }
    def initialize(target:, drift: nil)
      @target = target
      @drift  = T.let(drift || Drift.new(target: target), Drift)
    end

    sig { returns(T::Array[Event]) }
    def events
      out      = @drift.out_of_band_rows
      previous = Array(@target.alerted_classes).map(&:to_s)
      fresh    = out.reject { |row| previous.include?(row.asset_class) }

      # Bookkeeping only: update_columns, so remembering an alert doesn't
      # count as an edit to the targets.
      now_out = out.map(&:asset_class).sort
      @target.update_columns(alerted_classes: now_out, updated_at: Time.current) if now_out != previous.sort

      fresh.map do |row|
        [ EVENT, {
          "asset_class"    => row.asset_class,
          "current_pct"    => row.current_pct,
          "target_pct"     => row.target_pct,
          "drift_pct"      => row.drift_pct,
          "drift_value"    => row.drift_value,
          "drift_band_pct" => @target.band,
          "direction"      => row.drift_pct.to_f.positive? ? "over" : "under"
        } ]
      end
    end
  end
end
