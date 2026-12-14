# typed: strict

module Api
  module Render
    # /api/v1/allocation (targets + drift) and /api/v1/allocation/plan (the
    # tax-aware rebalance suggestion). Also read by the get_dashboard MCP
    # tool, so an agent sees drift the way the Allocation section does.
    class Allocation < Api::Render::Base
      extend T::Sig

      sig { params(target: T.nilable(::AllocationTarget)).returns(T::Hash[Symbol, T.untyped]) }
      def index(target: ::AllocationTarget.first)
        drift = ::Allocation::Drift.new(target: target)
        rows  = drift.rows

        {
          as_of_date:      drift.as_of_date&.iso8601,
          total_value:     drift.total_value.round(2),
          targets_set:     !target.nil?,
          drift_band_pct:  target&.band || ::AllocationTarget::DEFAULT_DRIFT_BAND_PCT.to_f,
          targets:         (target&.target_map || {}).map { |klass, pct| { asset_class: klass, target_pct: pct.round(2) } }
                                                     .sort_by { |t| [ -t[:target_pct], t[:asset_class] ] },
          classes:         rows.map { |row| class_row(row) },
          out_of_band_count: rows.count(&:out_of_band)
        }
      end

      sig { returns(T::Hash[Symbol, T.untyped]) }
      def plan
        ::Allocation::RebalancePlan.new(new_cash: new_cash_param).call
      end

      private

      sig { returns(Float) }
      def new_cash_param
        raw = params[:new_cash]
        return 0.0 if raw.blank?

        raise ActionController::BadRequest, "new_cash must be a number" unless raw.to_s.match?(::AllocationTarget::NUMBER)

        value = raw.to_s.to_f
        raise ActionController::BadRequest, "new_cash must be zero or more" if value.negative?

        value
      end

      # Every key, nulls included (T::Struct#serialize drops nil fields).
      sig { params(row: ::Allocation::Drift::Row).returns(T::Hash[Symbol, T.untyped]) }
      def class_row(row)
        {
          asset_class: row.asset_class,
          value:       row.value,
          current_pct: row.current_pct,
          target_pct:  row.target_pct,
          drift_pct:   row.drift_pct,
          drift_value: row.drift_value,
          out_of_band: row.out_of_band
        }
      end
    end
  end
end
