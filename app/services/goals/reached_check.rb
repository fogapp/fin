# typed: strict

module Goals
  # Publishes goal.reached the first time a goal's progress crosses its
  # target. Edge-stamped on the goal (`reached_at`), like the budget
  # thresholds: the event fires once per crossing, and the stamp clears if
  # the balance falls back below the target, so a goal that's drawn down and
  # refilled announces itself again.
  #
  # Progress moves with balances (syncs, manual edits, market prices), not
  # with writes to the goal, so this runs from Goals::ReachedScanJob and
  # after a goal is created or edited.
  module ReachedCheck
    extend T::Sig

    sig { params(goals: T::Array[::SavingsGoal], today: Date).void }
    def self.call(goals, today: Date.current)
      return if goals.empty?

      progress = Progress.for(goals, today: today)
      goals.each do |goal|
        row = progress.fetch(goal.id)
        check(goal, row.fetch(:current_amount))
      end
    end

    sig { params(goal: ::SavingsGoal, current: Float).void }
    def self.check(goal, current)
      target = goal.target_amount.to_f
      if current >= target && goal.reached_at.nil?
        # update_columns: the stamp is bookkeeping, not a financial write, so
        # it shouldn't rotate the household's cache keys.
        goal.update_columns(reached_at: Time.current)
        Workflows::Events.publish(
          "goal.reached",
          subject: goal,
          payload: {
            "name"           => goal.name,
            "target_amount"  => target.round(2),
            "current_amount" => current.round(2),
            "target_date"    => goal.target_date&.iso8601
          }
        )
      elsif current < target && !goal.reached_at.nil?
        goal.update_columns(reached_at: nil)
      end
    end
  end
end
