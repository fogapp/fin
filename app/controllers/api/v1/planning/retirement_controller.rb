# typed: true

module Api
  module V1
    module Planning
      # The Planning page's retirement / FIRE section. GET serves the
      # projection on the saved plan (or the defaults, unsaved), through the
      # response cache: it values the whole household (NetWorthHistory) and
      # runs a 1,000-path simulation, and a plan write bumps the household's
      # data version like any other financial write. PUT upserts the plan and
      # answers with the projection run on it.
      class RetirementController < BaseController
        # GET /api/v1/planning/retirement
        def show
          render_cached("planning_retirement") { renderer.show }
        end

        # PUT /api/v1/planning/retirement
        def update
          # HouseholdScoped#assign_household_from_current fills household_id on create.
          plan = ::RetirementPlan.current
          plan.update!(plan_params)
          render json: renderer.show(plan)
        end

        private

        # Spelled out rather than `renders_with`, which Sorbet can't see through.
        def renderer
          @renderer ||= Api::Render::Retirement.new(params: params)
        end

        def plan_params
          permitted = params.permit(
            :annual_spending, :annual_contribution, :withdrawal_rate, :expected_real_return,
            :return_volatility, :target_retirement_age, :include_home_equity
          ).to_h
          permitted[:members] = members_param if params.key?(:members)
          permitted
        end

        # [{ name, birth_year }] with birth years coerced to integers (an
        # unparseable one becomes nil, which the model rejects with its own
        # message rather than a 500).
        def members_param
          Array(params[:members]).map do |member|
            next { "name" => "", "birth_year" => nil } unless member.is_a?(ActionController::Parameters)

            member = member.permit(:name, :birth_year)
            { "name" => member[:name].to_s.strip.first(60), "birth_year" => Integer(member[:birth_year].to_s, exception: false) }
          end
        end
      end
    end
  end
end
