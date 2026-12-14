# typed: strict

module Planning
  # Monte Carlo accumulation run: `paths` independent portfolios, each grown
  # year by year at a return drawn from a normal distribution, with the
  # annual contribution added at the end of every year. Everything is in
  # real (today's) dollars, so there is no inflation step.
  #
  # The seed is fixed: the same inputs give the same bands every time, so a
  # reload doesn't wiggle the chart and the specs can pin exact numbers.
  #
  # Mean vs median. The return a person types ("5% real") is the rate money
  # compounds at — a geometric mean. Drawing annual returns from a normal
  # distribution *with that as its mean* would make the typical path grow at
  # roughly mean − σ²/2 instead (3.9% for 5% ± 15%), so the median band would
  # sit visibly below the deterministic line for no reason the user chose.
  # The draws therefore use the arithmetic mean that compounds to the stated
  # rate, g + σ²/2, and the median path tracks the deterministic projection.
  #
  # Caveat worth keeping in mind (docs/feature-explorations.md §3): i.i.d.
  # normal returns ignore mean reversion and fat tails, so the outer bands
  # are a model's opinion, not history's. This is the honest simple version;
  # historical-sequence simulation is the planned refinement.
  class MonteCarlo
    extend T::Sig

    PATHS = 1_000
    SEED  = 20_261_201
    # A year can't lose more than this; keeps a ‑5σ draw from flipping a
    # balance negative on return alone.
    WORST_YEAR = -0.95

    class Result < T::Struct
      # balances[year][path] — year 0 is today's starting balance.
      const :balances, T::Array[T::Array[Float]]
      const :paths, Integer
      const :seed, Integer

      extend T::Sig

      # The p-th percentile (0..100) of every year's balances, linearly
      # interpolated between ranks.
      sig { params(p: Numeric).returns(T::Array[Float]) }
      def percentile(p)
        balances.map { |year| Planning::MonteCarlo.percentile(year.sort, p) }
      end

      # Share of paths at or above `amount` in `year` (0..1).
      sig { params(year: Integer, amount: Float).returns(Float) }
      def share_at_or_above(year, amount)
        row = balances.fetch(year)
        row.count { |b| b >= amount }.fdiv(row.size)
      end
    end

    sig do
      params(start: Float, contribution: Float, mean: Float, stdev: Float, years: Integer,
             paths: Integer, seed: Integer).void
    end
    def initialize(start:, contribution:, mean:, stdev:, years:, paths: PATHS, seed: SEED)
      @start        = start
      @contribution = contribution
      @mean         = mean
      @stdev        = stdev
      @years        = years
      @paths        = paths
      @seed         = seed
    end

    sig { returns(Result) }
    def run
      rng = Random.new(@seed)
      drift = @mean + (@stdev**2) / 2.0
      balances = Array.new(@years + 1) { Array.new(@paths, 0.0) }

      @paths.times do |path|
        balance = [ @start, 0.0 ].max
        balances.fetch(0)[path] = balance
        1.upto(@years) do |year|
          r = [ drift + @stdev * standard_normal(rng), WORST_YEAR ].max
          balance = [ balance * (1 + r) + @contribution, 0.0 ].max
          balances.fetch(year)[path] = balance
        end
      end

      Result.new(balances: balances, paths: @paths, seed: @seed)
    end

    # Linear-interpolated percentile of an already sorted array.
    sig { params(sorted: T::Array[Float], p: Numeric).returns(Float) }
    def self.percentile(sorted, p)
      return 0.0 if sorted.empty?

      rank  = (p.to_f / 100.0) * (sorted.size - 1)
      lower = rank.floor
      upper = rank.ceil
      lo = T.must(sorted[lower])
      lo + (T.must(sorted[upper]) - lo) * (rank - lower)
    end

    private

    # Box–Muller. One draw per call (the pair's second value is discarded) —
    # simpler to keep reproducible than caching the spare, and 60k draws are
    # nothing.
    sig { params(rng: Random).returns(Float) }
    def standard_normal(rng)
      u1 = 1.0 - rng.rand # (0, 1] so the log is finite
      u2 = rng.rand
      Math.sqrt(-2.0 * Math.log(u1)) * Math.cos(2.0 * Math::PI * u2)
    end
  end
end
