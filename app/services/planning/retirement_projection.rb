# typed: strict

module Planning
  # The FIRE arithmetic, as a pure function of its inputs (no database): the
  # FIRE number, progress toward it, the year a deterministic projection
  # reaches it, the coast-FIRE number, and a Monte Carlo fan around the
  # deterministic line. Planning::RetirementInputs resolves the inputs from
  # the household's plan and ledger.
  #
  # Conventions:
  #   - Real dollars throughout: returns are real, so every figure is in
  #     today's money and the FIRE number needs no inflating.
  #   - Annual steps, contribution at the end of each year.
  #   - Contributions continue until the target age; the projection describes
  #     the accumulation phase, not drawdown.
  #   - The target age is measured against the first listed member. With no
  #     member entered, nothing age-based is answered and the chart runs a
  #     fixed DEFAULT_HORIZON.
  class RetirementProjection
    extend T::Sig

    DEFAULT_HORIZON = 30
    MIN_HORIZON     = 10
    MAX_HORIZON     = 80
    # How far the deterministic search for the FI year looks before giving up.
    MAX_FI_YEARS    = 100

    class Inputs < T::Struct
      const :starting_balance, Float
      const :annual_spending, Float
      const :annual_contribution, Float
      # Fractions, not percents: 0.04, 0.05, 0.15.
      const :withdrawal_rate, Float
      const :real_return, Float
      const :volatility, Float
      const :current_age, T.nilable(Integer)
      const :target_age, Integer
      const :start_year, Integer
    end

    sig { params(inputs: Inputs, paths: Integer, seed: Integer).void }
    def initialize(inputs, paths: MonteCarlo::PATHS, seed: MonteCarlo::SEED)
      @inputs = inputs
      @paths  = paths
      @seed   = seed
    end

    sig { returns(T::Hash[Symbol, T.untyped]) }
    def call
      fire = fire_number
      monte_carlo = MonteCarlo.new(
        start: start, contribution: @inputs.annual_contribution,
        mean: @inputs.real_return, stdev: @inputs.volatility,
        years: horizon, paths: @paths, seed: @seed
      ).run
      deterministic = deterministic_path(horizon)
      to_fi = years_to_fi
      age   = @inputs.current_age
      coast = coast_fire_number

      {
        results: {
          fire_number:         fire&.round(2),
          progress_percent:    fire && fire.positive? ? (start / fire * 100).round(1) : nil,
          years_to_fi:         to_fi,
          fi_year:             to_fi && (@inputs.start_year + to_fi),
          fi_age:              to_fi && age && (age + to_fi),
          coast_fire_number:   coast&.round(2),
          coast_fire_reached:  coast.nil? ? nil : start >= coast,
          success_probability: fire && (monte_carlo.share_at_or_above(probability_year, fire) * 100).round(1),
          probability_year:    @inputs.start_year + probability_year,
          years_to_target:     years_to_target,
          horizon_years:       horizon,
          paths:               monte_carlo.paths,
          seed:                monte_carlo.seed
        },
        series: series(deterministic, monte_carlo)
      }
    end

    # Spend ÷ withdrawal rate; nil without a spend to fund (no cashflow data
    # and nothing entered), where any number would be invented.
    sig { returns(T.nilable(Float)) }
    def fire_number
      return nil unless @inputs.annual_spending.positive? && @inputs.withdrawal_rate.positive?

      @inputs.annual_spending / @inputs.withdrawal_rate
    end

    # Whole years until the deterministic path first reaches the FIRE number
    # (0 = already there); nil when it never does within MAX_FI_YEARS.
    sig { returns(T.nilable(Integer)) }
    def years_to_fi
      fire = fire_number
      return nil if fire.nil?

      balance = start
      (0..MAX_FI_YEARS).each do |year|
        return year if balance >= fire

        balance = step(balance, @inputs.real_return)
      end
      nil
    end

    # What the portfolio must hold today to reach the FIRE number by the
    # target age on growth alone, with no further contributions.
    sig { returns(T.nilable(Float)) }
    def coast_fire_number
      fire = fire_number
      years = years_to_target
      return nil if fire.nil? || years.nil?

      fire / ((1 + @inputs.real_return)**years)
    end

    sig { returns(T.nilable(Integer)) }
    def years_to_target
      age = @inputs.current_age
      age && [ @inputs.target_age - age, 0 ].max
    end

    sig { returns(Integer) }
    def horizon
      (years_to_target || DEFAULT_HORIZON).clamp(MIN_HORIZON, MAX_HORIZON)
    end

    private

    sig { returns(Float) }
    def start
      [ @inputs.starting_balance, 0.0 ].max
    end

    # The year whose balances decide "reached by the target age": the target
    # year itself (a path that touched the number and fell back can't retire
    # on it), or the end of the chart when no age is known.
    sig { returns(Integer) }
    def probability_year
      [ years_to_target || horizon, horizon ].min
    end

    sig { params(balance: Float, rate: Float).returns(Float) }
    def step(balance, rate)
      [ balance * (1 + rate) + @inputs.annual_contribution, 0.0 ].max
    end

    sig { params(years: Integer).returns(T::Array[Float]) }
    def deterministic_path(years)
      balance = start
      [ balance ] + Array.new(years) { balance = step(balance, @inputs.real_return) }
    end

    sig { params(deterministic: T::Array[Float], monte_carlo: MonteCarlo::Result).returns(T::Array[T::Hash[Symbol, T.untyped]]) }
    def series(deterministic, monte_carlo)
      p10 = monte_carlo.percentile(10)
      p50 = monte_carlo.percentile(50)
      p90 = monte_carlo.percentile(90)
      age = @inputs.current_age

      deterministic.each_with_index.map do |value, year|
        {
          year:          @inputs.start_year + year,
          age:           age && (age + year),
          deterministic: value.round,
          p10:           T.must(p10[year]).round,
          p50:           T.must(p50[year]).round,
          p90:           T.must(p90[year]).round
        }
      end
    end
  end
end
