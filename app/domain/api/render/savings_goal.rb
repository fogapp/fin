# typed: strict

module Api
  module Render
    # Savings goals for /api/v1/planning/goals: the stored goal plus its
    # computed progress (::Goals::Progress). The list loads balances and
    # transfers once for every goal.
    class SavingsGoal < Api::Render::Base
      extend T::Sig

      sig { returns(T::Array[T::Hash[Symbol, T.untyped]]) }
      def index
        goals = ::SavingsGoal.includes(goal_accounts: :account)
                             .order(Arel.sql("target_date ASC NULLS LAST"), :created_at)
                             .to_a
        progress = ::Goals::Progress.for(goals)
        goals.map { |goal| serialize(goal, progress.fetch(goal.id)) }
      end

      sig { params(goal: ::SavingsGoal).returns(T::Hash[Symbol, T.untyped]) }
      def goal(goal)
        serialize(goal, ::Goals::Progress.for([ goal ]).fetch(goal.id))
      end

      private

      sig { params(goal: ::SavingsGoal, progress: T::Hash[Symbol, T.untyped]).returns(T::Hash[Symbol, T.untyped]) }
      def serialize(goal, progress)
        {
          id:            goal.id,
          name:          goal.name,
          target_amount: goal.target_amount.to_f,
          target_date:   goal.target_date&.iso8601,
          reached_at:    goal.reached_at&.iso8601,
          created_at:    goal.created_at.iso8601
        }.merge(progress)
      end
    end
  end
end
