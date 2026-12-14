# typed: strict

module Allocation
  # Where the household's mix stands against its targets.
  #
  # The universe and the taxonomy are the allocation widget's, on purpose:
  # the current positions Positions::CurrentPositions resolves (the same
  # relation the portfolio page and dashboard read), grouped by
  # position_snapshots.asset_class with a blank class reading "Other"
  # (Api::Render::Dashboard#allocation). So:
  #
  #   - cash counts only as the brokerage holdings that carry it (a money
  #     market fund or sweep imported with asset class "Cash"); bank
  #     balances are not in the investable universe;
  #   - real estate does not count — properties live in net worth, not in
  #     position snapshots;
  #   - crypto counts, as the "Crypto" class CoinMarketCap/Coinbase
  #     positions carry.
  #
  # A class that is held but has no target is treated as a 0% target (all of
  # it is drift); a class with a target that isn't held shows 0% current.
  class Drift
    extend T::Sig

    OTHER = "Other"

    class Row < T::Struct
      const :asset_class, String
      const :value, Float
      const :current_pct, Float
      const :target_pct, T.nilable(Float)
      const :drift_pct, T.nilable(Float)
      const :drift_value, T.nilable(Float)
      const :out_of_band, T::Boolean
    end

    sig { params(target: T.nilable(AllocationTarget), current: Positions::CurrentPositions).void }
    def initialize(target: AllocationTarget.first, current: Positions::CurrentPositions.new)
      @target  = target
      @current = current
    end

    sig { returns(T.nilable(AllocationTarget)) }
    attr_reader :target

    sig { returns(T.nilable(Date)) }
    def as_of_date
      @current.as_of_date
    end

    # The class label a snapshot's asset_class reads as.
    sig { params(raw: T.nilable(String)).returns(String) }
    def self.class_label(raw)
      raw.nil? || raw.empty? ? OTHER : raw
    end

    # {class => market value}, the allocation widget's grouping.
    sig { returns(T::Hash[String, Float]) }
    def values_by_class
      @values_by_class ||= T.let(
        @current.relation
          .group(Arel.sql("COALESCE(NULLIF(asset_class, ''), '#{OTHER}')"))
          .sum(:market_value)
          .transform_keys(&:to_s)
          .transform_values(&:to_f),
        T.nilable(T::Hash[String, Float])
      )
    end

    sig { returns(Float) }
    def total_value
      values_by_class.values.sum.to_f
    end

    sig { returns(T::Array[Row]) }
    def rows
      @rows ||= T.let(build_rows, T.nilable(T::Array[Row]))
    end

    sig { returns(T::Array[Row]) }
    def out_of_band_rows
      rows.select(&:out_of_band)
    end

    private

    sig { returns(T::Array[Row]) }
    def build_rows
      values  = values_by_class
      targets = @target&.target_map
      total   = total_value
      band    = @target&.band || AllocationTarget::DEFAULT_DRIFT_BAND_PCT.to_f

      classes = (values.keys + (targets&.keys || [])).uniq
      rows = classes.map do |klass|
        value       = values.fetch(klass, 0.0)
        current_pct = total.positive? ? value / total * 100 : 0.0
        target_pct  = targets && targets.fetch(klass, 0.0)
        drift_pct   = target_pct && current_pct - target_pct
        drift_value = target_pct && value - (target_pct / 100 * total)

        Row.new(
          asset_class: klass,
          value:       value.round(2).to_f,
          current_pct: current_pct.round(2).to_f,
          target_pct:  target_pct&.round(2)&.to_f,
          drift_pct:   drift_pct&.round(2)&.to_f,
          drift_value: drift_value&.round(2)&.to_f,
          # Strictly outside: sitting exactly on the band edge is in.
          out_of_band: drift_pct ? total > 0 && drift_pct.abs > band + 1e-9 : false
        )
      end

      # Largest target first, then largest holding, then name — stable for
      # the UI and for tests.
      rows.sort_by { |r| [ -(r.target_pct || 0.0), -r.value, r.asset_class ] }
    end
  end
end
