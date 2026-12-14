require "rails_helper"

RSpec.describe "Api::V1::Planning", type: :request do
  let(:token)        { create(:api_token) }
  let(:auth_headers) { { "Authorization" => "Bearer #{token.raw_token}" } }
  let(:today)        { Date.new(2026, 11, 15) }

  around { |example| travel_to(today) { example.run } }

  describe "GET /api/v1/planning/retirement" do
    let(:checking) { create(:account, name: "Checking", account_type: "Checking", balance: 200_000) }

    before do
      # Last twelve closed months: Nov 2025 – Oct 2026. 10k in and 6k out a month.
      (0..11).each do |i|
        day = Date.new(2025, 11, 10) >> i
        create(:cash_transaction, :bank, :credit, account: checking, amount: 10_000, transaction_date: day)
        create(:cash_transaction, :bank, :debit, account: checking, amount: -6_000, transaction_date: day)
      end
      # This month's partial data stays out of the defaults.
      create(:cash_transaction, :bank, :debit, account: checking, amount: -50_000, transaction_date: today)
    end

    it "defaults spending and contribution to the trailing twelve closed months" do
      get "/api/v1/planning/retirement", headers: auth_headers

      expect(response).to have_http_status(:ok)
      body = response.parsed_body
      expect(body["assumptions"]).to include("persisted" => false, "annual_spending" => nil, "withdrawal_rate" => 4.0,
                                             "expected_real_return" => 5.0, "return_volatility" => 15.0,
                                             "target_retirement_age" => 65, "include_home_equity" => false, "members" => [])
      expect(body["defaults"]).to include("annual_spending" => 72_000.0, "annual_contribution" => 48_000.0,
                                          "from" => "2025-11-01", "to" => "2026-10-31")
      expect(body["inputs"]).to include("annual_spending" => 72_000.0, "annual_spending_source" => "trailing",
                                        "annual_contribution" => 48_000.0, "current_age" => nil)
      expect(body["results"]).to include("fire_number" => 1_800_000.0, "horizon_years" => 30)
    end

    it "leaves home equity out of the starting balance unless the plan includes it" do
      property = create(:real_estate_property, name: "Home")
      create(:real_estate_valuation, real_estate_property: property, as_of: today - 10, amount: 500_000)

      get "/api/v1/planning/retirement", headers: auth_headers
      inputs = response.parsed_body["inputs"]
      expect(inputs["home_equity"]).to eq(500_000.0)
      expect(inputs["starting_balance"]).to eq(inputs["net_worth"] - 500_000.0)

      put "/api/v1/planning/retirement", params: { include_home_equity: true }, headers: auth_headers, as: :json
      inputs = response.parsed_body["inputs"]
      expect(inputs["starting_balance"]).to eq(inputs["net_worth"])
    end

    it "saves the plan, and the cached GET follows the write" do
      get "/api/v1/planning/retirement", headers: auth_headers
      expect(response.parsed_body.dig("results", "fi_age")).to be_nil

      put "/api/v1/planning/retirement",
          params: { annual_spending: 60_000, annual_contribution: nil, withdrawal_rate: 3.5, target_retirement_age: 55,
                    members: [ { name: "Alex", birth_year: 1986 }, { name: "Sam", birth_year: "1988" } ] },
          headers: auth_headers, as: :json
      expect(response).to have_http_status(:ok)
      expect(RetirementPlan.count).to eq(1)

      get "/api/v1/planning/retirement", headers: auth_headers
      body = response.parsed_body
      expect(body["assumptions"]).to include("persisted" => true, "annual_spending" => 60_000.0, "annual_contribution" => nil,
                                             "withdrawal_rate" => 3.5)
      expect(body["assumptions"]["members"]).to eq([
        { "name" => "Alex", "birth_year" => 1986, "age" => 40 },
        { "name" => "Sam", "birth_year" => 1988, "age" => 38 }
      ])
      expect(body["inputs"]).to include("annual_spending_source" => "plan", "annual_contribution_source" => "trailing",
                                        "current_age" => 40)
      expect(body["results"]).to include("fire_number" => be_within(0.01).of(60_000 / 0.035), "years_to_target" => 15)
      expect(body["series"].first).to include("year" => 2026, "age" => 40)
    end

    it "rejects a member without a usable birth year" do
      put "/api/v1/planning/retirement", params: { members: [ { name: "Alex", birth_year: "soon" } ] },
                                         headers: auth_headers, as: :json
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.parsed_body["error"]).to include("birth year")
    end
  end

  describe "savings goals" do
    let(:hysa) { create(:account, name: "HYSA", account_type: "Savings", balance: 12_000) }
    let(:brokerage) { create(:account, name: "Brokerage", balance: 40_000) }

    def create_goal(accounts)
      post "/api/v1/planning/goals",
           params: { name: "House", target_amount: 60_000, target_date: "2028-11-30", accounts: accounts },
           headers: auth_headers, as: :json
    end

    it "creates a goal funded by a fixed earmark and a share" do
      create_goal([ { account_id: hysa.id, allocation: "fixed", fixed_amount: 10_000 },
                    { account_id: brokerage.id, allocation: "share", share_percent: 25 } ])

      expect(response).to have_http_status(:created)
      body = response.parsed_body
      expect(body).to include("name" => "House", "current_amount" => 20_000.0, "remaining_amount" => 40_000.0,
                              "required_monthly" => be_within(0.01).of(40_000 / 24.0), "status" => "behind")
      expect(body["accounts"].map { |a| [ a["account_name"], a["counted"] ] }).to contain_exactly([ "HYSA", 10_000.0 ], [ "Brokerage", 10_000.0 ])
    end

    it "replaces the links on update, keeping links for accounts still listed" do
      create_goal([ { account_id: hysa.id, allocation: "fixed", fixed_amount: 10_000 },
                    { account_id: brokerage.id } ])
      goal_id = response.parsed_body["id"]
      hysa_link_id = SavingsGoalAccount.find_by(account: hysa).id

      patch "/api/v1/planning/goals/#{goal_id}",
            params: { accounts: [ { account_id: hysa.id, allocation: "full", fixed_amount: 10_000 } ] },
            headers: auth_headers, as: :json

      expect(response).to have_http_status(:ok)
      links = SavingsGoalAccount.where(savings_goal_id: goal_id)
      expect(links.map(&:id)).to eq([ hysa_link_id ])
      expect(links.first).to have_attributes(allocation: SavingsGoalAccount::Allocation::Full, fixed_amount: nil)
      expect(response.parsed_body["current_amount"]).to eq(12_000.0)
    end

    it "keeps the links when an update leaves accounts out" do
      create_goal([ { account_id: hysa.id } ])
      goal_id = response.parsed_body["id"]

      patch "/api/v1/planning/goals/#{goal_id}", params: { name: "Bigger house" }, headers: auth_headers, as: :json
      expect(response.parsed_body).to include("name" => "Bigger house", "current_amount" => 12_000.0)
    end

    it "lists goals, dated ones first" do
      create_goal([ { account_id: hysa.id } ])
      post "/api/v1/planning/goals", params: { name: "Someday", target_amount: 1_000_000, accounts: [ { account_id: hysa.id } ] },
                                     headers: auth_headers, as: :json

      get "/api/v1/planning/goals", headers: auth_headers
      expect(response.parsed_body.map { |g| g["name"] }).to eq([ "House", "Someday" ])
    end

    it "404s an account from another household" do
      foreign = Current.set(household: create(:household)) { create(:account) }
      create_goal([ { account_id: foreign.id } ])
      expect(response).to have_http_status(:not_found)
      expect(SavingsGoal.count).to eq(0)
    end

    it "422s an unknown allocation, a missing amount, and an external account" do
      create_goal([ { account_id: hysa.id, allocation: "most" } ])
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.parsed_body["error"]).to include("allocation must be one of")

      create_goal([ { account_id: hysa.id, allocation: "fixed" } ])
      expect(response).to have_http_status(:unprocessable_content)

      external = create(:account, kind: "external", broker: nil, name: "Mom's account")
      create_goal([ { account_id: external.id } ])
      expect(response).to have_http_status(:unprocessable_content)
    end

    it "publishes goal.reached when a goal is created already met" do
      create(:workflow, trigger_type: "goal.reached")
      Workflows::Events.reset_cache

      expect {
        post "/api/v1/planning/goals", params: { name: "Cushion", target_amount: 5_000, accounts: [ { account_id: hysa.id } ] },
                                       headers: auth_headers, as: :json
      }.to have_enqueued_job(Workflows::DispatchJob).with("goal.reached", anything, "SavingsGoal", anything, anything)
      expect(response.parsed_body["reached_at"]).to be_present
      expect(response.parsed_body["status"]).to eq("reached")
    end

    it "deletes a goal and its links" do
      create_goal([ { account_id: hysa.id } ])
      goal_id = response.parsed_body["id"]

      delete "/api/v1/planning/goals/#{goal_id}", headers: auth_headers
      expect(response).to have_http_status(:no_content)
      expect(SavingsGoal.count).to eq(0)
      expect(SavingsGoalAccount.count).to eq(0)
    end
  end
end
