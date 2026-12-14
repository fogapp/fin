# typed: strict

module Goals
  # Where each savings goal stands: what its linked accounts count toward it
  # today, the confirmed transfers that moved it month by month, the monthly
  # rate that implies, when that rate finishes the job, and — given a target
  # date — what it would take and whether the household is on track.
  #
  # Progress is balances, contributions are transfers. They differ on
  # purpose: interest and market growth raise the balance without being a
  # contribution, so the projection (remaining ÷ rate) is conservative for
  # accounts that earn. A transfer between two accounts of the same goal is
  # neither in nor out.
  #
  # Batch entry point (`for`) loads balances and transfers once for all goals.
  class Progress
    extend T::Sig

    # The rate is the average of this many closed months: long enough to
    # smooth a skipped month, short enough to follow a raise in the auto-transfer.
    RATE_MONTHS    = 6
    HISTORY_MONTHS = 12
    # Cents of slack, so a plan that exactly matches its requirement reads on track.
    TOLERANCE = 0.01

    class Status < T::Enum
      extend T::Sig

      include ApplicationEnum

      enums do
        Reached = new("reached")
        OnTrack = new("on_track")
        Behind = new("behind")
        NoTargetDate = new("no_target_date")
      end
    end

    sig { params(goals: T::Array[::SavingsGoal], today: Date).returns(T::Hash[String, T::Hash[Symbol, T.untyped]]) }
    def self.for(goals, today: Date.current)
      account_ids = goals.flat_map { |g| g.goal_accounts.map(&:account_id) }.uniq
      balances    = AccountBalances.call(account_ids)
      movements   = Movements.call(account_ids, from: history_from(today))

      goals.to_h { |goal| [ goal.id, new(goal, balances: balances, movements: movements, today: today).call ] }
    end

    sig { params(today: Date).returns(Date) }
    def self.history_from(today)
      (today.beginning_of_month << (HISTORY_MONTHS - 1))
    end

    sig do
      params(goal: ::SavingsGoal, balances: T::Hash[String, Float],
             movements: T::Array[Movements::Movement], today: Date).void
    end
    def initialize(goal, balances:, movements:, today: Date.current)
      @goal      = goal
      @balances  = balances
      @movements = movements
      @today     = today
    end

    sig { returns(T::Hash[Symbol, T.untyped]) }
    def call
      links   = @goal.goal_accounts.to_a
      target  = @goal.target_amount.to_f
      current = links.sum(0.0) { |link| link.counted(balance_of(link)) }.round(2).to_f
      history = monthly_history(links)
      rate    = monthly_rate(history)
      remaining = [ target - current, 0.0 ].max.to_f.round(2).to_f
      required  = required_monthly(remaining)

      {
        current_amount:            current,
        remaining_amount:          remaining,
        percent:                   target.positive? ? (current / target * 100).round(1) : 0.0,
        monthly_contribution_rate: rate,
        projected_completion:      projected_completion(remaining, rate),
        required_monthly:          required,
        status:                    status(remaining, rate, required).serialize,
        contribution_history:      history,
        accounts:                  links.map { |link| account_row(link) }
      }
    end

    private

    sig { params(link: ::SavingsGoalAccount).returns(Float) }
    def balance_of(link)
      @balances.fetch(link.account_id, 0.0)
    end

    # Net confirmed transfers into the goal per month, oldest first, the
    # current (partial) month last.
    sig { params(links: T::Array[::SavingsGoalAccount]).returns(T::Array[T::Hash[Symbol, T.untyped]]) }
    def monthly_history(links)
      by_account = links.index_by(&:account_id)
      first      = self.class.history_from(@today)
      months     = Array.new(HISTORY_MONTHS) { |i| (first >> i).strftime("%Y-%m") }
      totals     = months.index_with { 0.0 }

      @movements.each do |movement|
        into = by_account[movement.to_account_id]
        out  = by_account[movement.from_account_id]
        next if into.nil? == out.nil? # untouched, or moved within the goal

        link   = into || out
        next if link.nil?

        signed = into ? movement.amount : -movement.amount
        month  = movement.moved_on.strftime("%Y-%m")
        next unless totals.key?(month)

        totals[month] = totals.fetch(month) + signed * link.contribution_weight(balance_of(link))
      end

      totals.map { |month, amount| { month: month, amount: amount.round(2) } }
    end

    # Average of the last RATE_MONTHS closed months (the current month is
    # still filling).
    sig { params(history: T::Array[T::Hash[Symbol, T.untyped]]).returns(Float) }
    def monthly_rate(history)
      closed = T.must(history[0...-1]).last(RATE_MONTHS)
      (closed.sum(0.0) { |row| row[:amount].to_f } / RATE_MONTHS).round(2).to_f
    end

    # The month the rate closes the gap, as "YYYY-MM"; nil when reached or
    # when nothing is going in.
    sig { params(remaining: Float, rate: Float).returns(T.nilable(String)) }
    def projected_completion(remaining, rate)
      return nil if remaining.zero? || rate <= 0

      (@today.beginning_of_month >> (remaining / rate).ceil).strftime("%Y-%m")
    end

    # Per month from now to the target date's month. A target this month or
    # already past needs the whole remainder now.
    sig { params(remaining: Float).returns(T.nilable(Float)) }
    def required_monthly(remaining)
      target_date = @goal.target_date
      return nil if target_date.nil? || remaining.zero?

      months_left = (target_date.year * 12 + target_date.month) - (@today.year * 12 + @today.month)
      return remaining if months_left <= 0

      (remaining / months_left).round(2).to_f
    end

    sig { params(remaining: Float, rate: Float, required: T.nilable(Float)).returns(Status) }
    def status(remaining, rate, required)
      return Status::Reached if remaining.zero?
      return Status::NoTargetDate if @goal.target_date.nil?
      return Status::Behind if T.must(@goal.target_date) < @today

      rate + TOLERANCE >= required.to_f ? Status::OnTrack : Status::Behind
    end

    sig { params(link: ::SavingsGoalAccount).returns(T::Hash[Symbol, T.untyped]) }
    def account_row(link)
      balance = balance_of(link)
      {
        id:            link.id,
        account_id:    link.account_id,
        account_name:  T.must(link.account).name,
        allocation:    link.allocation.serialize,
        fixed_amount:  link.fixed_amount&.to_f,
        share_percent: link.share_percent&.to_f,
        balance:       balance.round(2),
        counted:       link.counted(balance).round(2)
      }
    end
  end
end
