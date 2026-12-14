# typed: true

module Api
  module V1
    module Planning
      # Savings goals. Each write sends the goal's whole account list
      # (`accounts`): links for accounts already on the goal are updated in
      # place, missing ones are removed, new ones added. Leaving `accounts`
      # out of an update keeps the links as they are. Accounts are resolved
      # through the household-scoped Account model, so another household's
      # account is a 404, never a stored link.
      class GoalsController < BaseController
        # GET /api/v1/planning/goals
        def index
          render json: renderer.index
        end

        # POST /api/v1/planning/goals
        def create
          goal = ::SavingsGoal.new(goal_params)
          assign_accounts(goal)
          goal.save!
          check_reached(goal)
          render json: renderer.goal(goal), status: :created
        end

        # PATCH /api/v1/planning/goals/:id
        def update
          goal = find_goal
          goal.assign_attributes(goal_params)
          assign_accounts(goal) if params.key?(:accounts)
          goal.save!
          check_reached(goal)
          render json: renderer.goal(goal)
        end

        # DELETE /api/v1/planning/goals/:id
        def destroy
          ::SavingsGoal.find(params[:id]).destroy!
          head :no_content
        end

        private

        # Spelled out rather than `renders_with`, which Sorbet can't see through.
        def renderer
          @renderer ||= Api::Render::SavingsGoal.new(params: params)
        end

        def find_goal
          ::SavingsGoal.includes(goal_accounts: :account).find(params[:id])
        end

        def goal_params
          params.permit(:name, :target_amount, :target_date)
        end

        def assign_accounts(goal)
          existing = goal.goal_accounts.index_by(&:account_id)
          wanted = Array(params[:accounts]).map do |raw|
            raise ActionController::BadRequest, "accounts must be objects" unless raw.is_a?(ActionController::Parameters)

            # The account is looked up, never mass-assigned.
            account = ::Account.find(raw.require(:account_id).to_s)
            raw = raw.permit(:allocation, :fixed_amount, :share_percent)
            link = existing[account.id] || goal.goal_accounts.build(account: account)
            allocation = enum_param_from(raw)
            # Only the amount the allocation uses is kept, so switching a
            # link back to "full" doesn't leave a stale earmark behind.
            link.assign_attributes(
              allocation:    allocation,
              fixed_amount:  allocation == ::SavingsGoalAccount::Allocation::Fixed ? raw[:fixed_amount].presence : nil,
              share_percent: allocation == ::SavingsGoalAccount::Allocation::Share ? raw[:share_percent].presence : nil
            )
            link
          end

          (existing.values - wanted).each(&:mark_for_destruction)
        end

        def enum_param_from(raw)
          value = raw[:allocation].presence || ::SavingsGoalAccount::Allocation::Full.serialize
          ::SavingsGoalAccount::Allocation.try_deserialize(value.to_s) || raise(
            InvalidEnumParam,
            "allocation must be one of: #{::SavingsGoalAccount::Allocation.values.map(&:serialize).join(', ')}"
          )
        end

        # A new or retargeted goal may already be met; say so now rather than
        # at the next hourly sweep.
        def check_reached(goal)
          goal.reload
          ::Goals::ReachedCheck.call([ goal ])
        end
      end
    end
  end
end
