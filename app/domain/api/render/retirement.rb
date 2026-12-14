# typed: strict

module Api
  module Render
    # /api/v1/planning/retirement: the household's FIRE assumptions, what
    # each resolved to (entered, or the trailing-twelve-month default), and
    # the projection run on them. The arithmetic is in
    # ::Planning::RetirementProjection; this class resolves inputs and owns
    # the payload shape. Rates are percents on the wire, as entered.
    class Retirement < Api::Render::Base
      extend T::Sig

      sig { params(plan: ::RetirementPlan).returns(T::Hash[Symbol, T.untyped]) }
      def show(plan = ::RetirementPlan.current)
        today    = Date.current
        trailing = ::Planning::TrailingCashflow.new(today: today)
        assets   = ::Planning::InvestableAssets.new(include_home_equity: plan.include_home_equity).call

        spend        = plan.annual_spending&.to_f || trailing.spend
        contribution = plan.annual_contribution&.to_f || trailing.savings
        age          = plan.primary_age(today.year)

        projection = ::Planning::RetirementProjection.new(
          ::Planning::RetirementProjection::Inputs.new(
            starting_balance:    assets.fetch(:amount),
            annual_spending:     spend,
            annual_contribution: contribution,
            withdrawal_rate:     plan.withdrawal_rate.to_f / 100.0,
            real_return:         plan.expected_real_return.to_f / 100.0,
            volatility:          plan.return_volatility.to_f / 100.0,
            current_age:         age,
            target_age:          plan.target_retirement_age.to_i,
            start_year:          today.year
          )
        ).call

        {
          assumptions: assumptions(plan, today.year),
          defaults: {
            annual_spending:     trailing.spend,
            annual_contribution: trailing.savings,
            from:                trailing.from.iso8601,
            to:                  trailing.to.iso8601
          },
          inputs: {
            annual_spending:            spend.round(2),
            annual_spending_source:     plan.annual_spending.nil? ? "trailing" : "plan",
            annual_contribution:        contribution.round(2),
            annual_contribution_source: plan.annual_contribution.nil? ? "trailing" : "plan",
            starting_balance:           assets.fetch(:amount),
            net_worth:                  assets.fetch(:net_worth),
            home_equity:                assets.fetch(:home_equity),
            current_age:                age
          },
          results: projection.fetch(:results),
          series:  projection.fetch(:series)
        }
      end

      private

      sig { params(plan: ::RetirementPlan, year: Integer).returns(T::Hash[Symbol, T.untyped]) }
      def assumptions(plan, year)
        {
          persisted:             plan.persisted?,
          annual_spending:       plan.annual_spending&.to_f,
          annual_contribution:   plan.annual_contribution&.to_f,
          withdrawal_rate:       plan.withdrawal_rate.to_f,
          expected_real_return:  plan.expected_real_return.to_f,
          return_volatility:     plan.return_volatility.to_f,
          target_retirement_age: plan.target_retirement_age,
          include_home_equity:   plan.include_home_equity,
          members:               plan.member_list.map { |m| m.merge("age" => year - m.fetch("birth_year")) }
        }
      end
    end
  end
end
