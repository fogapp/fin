# Component schemas for the Planning page: the retirement / FIRE projection
# and savings goals. Names match frontend/src/api/types.ts.

OpenapiSchemas.register({
  RetirementMember: {
    type: :object,
    properties: {
      name: { type: :string },
      birth_year: { type: :integer },
      age: { type: :integer }
    },
    required: %w[name birth_year age]
  },
  RetirementAssumptions: {
    type: :object,
    description: "The saved plan (or the defaults, `persisted: false`). Rates are percents. A null " \
                 "spending or contribution means the trailing-twelve-month default is in use.",
    properties: {
      persisted: { type: :boolean },
      annual_spending: { type: :number, nullable: true },
      annual_contribution: { type: :number, nullable: true },
      withdrawal_rate: { type: :number },
      expected_real_return: { type: :number },
      return_volatility: { type: :number },
      target_retirement_age: { type: :integer },
      include_home_equity: { type: :boolean },
      members: { type: :array, items: { "$ref" => "#/components/schemas/RetirementMember" } }
    },
    required: %w[persisted annual_spending annual_contribution withdrawal_rate expected_real_return
                 return_volatility target_retirement_age include_home_equity members]
  },
  RetirementSeriesPoint: {
    type: :object,
    description: "One year of the projection, in today's dollars",
    properties: {
      year: { type: :integer },
      age: { type: :integer, nullable: true },
      deterministic: { type: :number },
      p10: { type: :number },
      p50: { type: :number },
      p90: { type: :number }
    },
    required: %w[year age deterministic p10 p50 p90]
  },
  RetirementProjection: {
    type: :object,
    properties: {
      assumptions: { "$ref" => "#/components/schemas/RetirementAssumptions" },
      defaults: {
        type: :object,
        description: "The trailing-twelve-month figures blank fields fall back to (closed months from..to)",
        properties: {
          annual_spending: { type: :number },
          annual_contribution: { type: :number },
          from: { type: :string, format: :date },
          to: { type: :string, format: :date }
        },
        required: %w[annual_spending annual_contribution from to]
      },
      inputs: {
        type: :object,
        description: "What the projection actually ran on",
        properties: {
          annual_spending: { type: :number },
          annual_spending_source: { type: :string, enum: %w[plan trailing] },
          annual_contribution: { type: :number },
          annual_contribution_source: { type: :string, enum: %w[plan trailing] },
          starting_balance: { type: :number, description: "Net worth, less home equity unless included" },
          net_worth: { type: :number },
          home_equity: { type: :number },
          current_age: { type: :integer, nullable: true }
        },
        required: %w[annual_spending annual_spending_source annual_contribution annual_contribution_source
                     starting_balance net_worth home_equity current_age]
      },
      results: {
        type: :object,
        properties: {
          fire_number: { type: :number, nullable: true },
          progress_percent: { type: :number, nullable: true },
          years_to_fi: { type: :integer, nullable: true },
          fi_year: { type: :integer, nullable: true },
          fi_age: { type: :integer, nullable: true },
          coast_fire_number: { type: :number, nullable: true },
          coast_fire_reached: { type: :boolean, nullable: true },
          success_probability: {
            type: :number, nullable: true,
            description: "Percent of simulated paths at or above the FIRE number in probability_year"
          },
          probability_year: { type: :integer },
          years_to_target: { type: :integer, nullable: true },
          horizon_years: { type: :integer },
          paths: { type: :integer },
          seed: { type: :integer }
        },
        required: %w[fire_number progress_percent years_to_fi fi_year fi_age coast_fire_number
                     coast_fire_reached success_probability probability_year years_to_target
                     horizon_years paths seed]
      },
      series: { type: :array, items: { "$ref" => "#/components/schemas/RetirementSeriesPoint" } }
    },
    required: %w[assumptions defaults inputs results series]
  },
  SavingsGoalAccount: {
    type: :object,
    properties: {
      id: { type: :string, format: :uuid },
      account_id: { type: :string, format: :uuid },
      account_name: { type: :string },
      allocation: { type: :string, enum: %w[full fixed share] },
      fixed_amount: { type: :number, nullable: true },
      share_percent: { type: :number, nullable: true },
      balance: { type: :number, description: "The account's value today" },
      counted: { type: :number, description: "The part of the balance this goal counts" }
    },
    required: %w[id account_id account_name allocation fixed_amount share_percent balance counted]
  },
  SavingsGoal: {
    type: :object,
    properties: {
      id: { type: :string, format: :uuid },
      name: { type: :string },
      target_amount: { type: :number },
      target_date: { type: :string, format: :date, nullable: true },
      reached_at: { type: :string, format: "date-time", nullable: true },
      created_at: { type: :string, format: "date-time" },
      current_amount: { type: :number },
      remaining_amount: { type: :number },
      percent: { type: :number },
      monthly_contribution_rate: {
        type: :number, description: "Average net confirmed transfers in over the last six closed months"
      },
      projected_completion: { type: :string, nullable: true, description: "YYYY-MM at the current rate" },
      required_monthly: { type: :number, nullable: true, description: "Per month to hit the target date" },
      status: { type: :string, enum: %w[reached on_track behind no_target_date] },
      contribution_history: {
        type: :array,
        items: {
          type: :object,
          properties: { month: { type: :string }, amount: { type: :number } },
          required: %w[month amount]
        }
      },
      accounts: { type: :array, items: { "$ref" => "#/components/schemas/SavingsGoalAccount" } }
    },
    required: %w[id name target_amount target_date reached_at created_at current_amount remaining_amount
                 percent monthly_contribution_rate projected_completion required_monthly status
                 contribution_history accounts]
  }
})
