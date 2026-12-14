require "swagger_helper"

RSpec.describe "Planning", type: :request do
  include WealthFixture

  let(:token)         { create(:api_token) }
  let(:Authorization) { "Bearer #{token.raw_token}" }
  let(:wealth)        { build_wealth_fixture }

  path "/api/v1/planning/retirement" do
    get "The retirement / FIRE projection on the household's plan" do
      tags "Planning"
      produces "application/json"
      description "An unsaved plan returns the defaults with `persisted: false`. Blank spending and " \
                  "contribution follow the trailing twelve closed months of cashflow. The Monte Carlo " \
                  "run uses a fixed seed, so the same inputs always give the same bands."

      response "200", "projection" do
        schema "$ref" => "#/components/schemas/RetirementProjection"
        before do
          wealth
          RetirementPlan.create!(members: [ { "name" => "Alex", "birth_year" => Date.current.year - 40 } ])
        end
        run_test!
      end
    end

    put "Save the retirement plan's assumptions" do
      tags "Planning"
      consumes "application/json"
      produces "application/json"
      parameter name: :body, in: :body, schema: {
        type: :object,
        properties: {
          annual_spending:       { type: :number, nullable: true, description: "Null = trailing twelve months" },
          annual_contribution:   { type: :number, nullable: true, description: "Null = trailing twelve months" },
          withdrawal_rate:       { type: :number, description: "Percent, e.g. 4" },
          expected_real_return:  { type: :number, description: "Percent, e.g. 5" },
          return_volatility:     { type: :number, description: "Percent standard deviation, e.g. 15" },
          target_retirement_age: { type: :integer },
          include_home_equity:   { type: :boolean },
          members: {
            type: :array,
            description: "Replaces the list. The first member's age is the one the target age is measured against.",
            items: {
              type: :object,
              properties: { name: { type: :string }, birth_year: { type: :integer } },
              required: %w[birth_year]
            }
          }
        }
      }

      response "200", "plan saved" do
        schema "$ref" => "#/components/schemas/RetirementProjection"
        let(:body) do
          { annual_spending: 72_000, withdrawal_rate: 3.5, target_retirement_age: 55,
            members: [ { name: "Alex", birth_year: Date.current.year - 38 } ] }
        end
        run_test!
      end

      response "422", "validation failed" do
        schema "$ref" => "#/components/schemas/ValidationErrors"
        let(:body) { { withdrawal_rate: 0 } }
        run_test!
      end
    end
  end

  path "/api/v1/planning/goals" do
    get "List savings goals with their progress" do
      tags "Planning"
      produces "application/json"

      response "200", "goals listed" do
        schema type: :array, items: { "$ref" => "#/components/schemas/SavingsGoal" }
        before do
          checking = wealth.checking
          SavingsGoal.new(name: "Emergency fund", target_amount: 30_000, target_date: Date.current + 1.year).tap do |goal|
            goal.goal_accounts.build(account: checking, allocation: "fixed", fixed_amount: 10_000)
            goal.save!
          end
        end
        run_test!
      end
    end

    post "Create a savings goal" do
      tags "Planning"
      consumes "application/json"
      produces "application/json"
      parameter name: :body, in: :body, schema: {
        type: :object,
        properties: {
          name:          { type: :string },
          target_amount: { type: :number },
          target_date:   { type: :string, format: :date, nullable: true },
          accounts: {
            type: :array,
            description: "The accounts funding the goal and how much of each counts",
            items: {
              type: :object,
              properties: {
                account_id:    { type: :string, format: :uuid },
                allocation:    { type: :string, enum: %w[full fixed share] },
                fixed_amount:  { type: :number, nullable: true, description: "Dollars, for allocation fixed" },
                share_percent: { type: :number, nullable: true, description: "0–100, for allocation share" }
              },
              required: %w[account_id]
            }
          }
        },
        required: %w[name target_amount accounts]
      }

      response "201", "goal created" do
        schema "$ref" => "#/components/schemas/SavingsGoal"
        let(:body) do
          { name: "Vacation", target_amount: 5_000, target_date: (Date.current + 6.months).iso8601,
            accounts: [ { account_id: wealth.checking.id, allocation: "share", share_percent: 25 } ] }
        end
        run_test!
      end

      response "422", "validation failed" do
        schema "$ref" => "#/components/schemas/ValidationErrors"
        let(:body) { { name: "No accounts", target_amount: 5_000, accounts: [] } }
        run_test!
      end
    end
  end

  path "/api/v1/planning/goals/{id}" do
    parameter name: :id, in: :path, type: :string, format: :uuid, required: true

    let(:goal) do
      SavingsGoal.new(name: "Car", target_amount: 20_000).tap do |goal|
        goal.goal_accounts.build(account: wealth.checking)
        goal.save!
      end
    end

    patch "Update a savings goal (an `accounts` list replaces the links)" do
      tags "Planning"
      consumes "application/json"
      produces "application/json"
      parameter name: :body, in: :body, schema: {
        type: :object,
        properties: {
          name:          { type: :string },
          target_amount: { type: :number },
          target_date:   { type: :string, format: :date, nullable: true },
          accounts: {
            type: :array,
            items: {
              type: :object,
              properties: {
                account_id:    { type: :string, format: :uuid },
                allocation:    { type: :string, enum: %w[full fixed share] },
                fixed_amount:  { type: :number, nullable: true },
                share_percent: { type: :number, nullable: true }
              },
              required: %w[account_id]
            }
          }
        }
      }

      response "200", "goal updated" do
        schema "$ref" => "#/components/schemas/SavingsGoal"
        let(:id)   { goal.id }
        let(:body) { { target_amount: 25_000 } }
        run_test!
      end

      response "404", "not found" do
        schema "$ref" => "#/components/schemas/Error"
        let(:id)   { SecureRandom.uuid }
        let(:body) { { target_amount: 25_000 } }
        run_test!
      end
    end

    delete "Delete a savings goal" do
      tags "Planning"

      response "204", "goal deleted" do
        let(:id) { goal.id }
        run_test!
      end
    end
  end
end
