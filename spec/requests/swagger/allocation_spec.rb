require "swagger_helper"

RSpec.describe "Allocation", type: :request do
  let(:token)         { create(:api_token) }
  let(:Authorization) { "Bearer #{token.raw_token}" }

  # Overweight equities in a taxable account with a loss lot bought back
  # recently, plus an IRA — enough for every part of the plan to show.
  let(:portfolio) do
    taxable = create(:account, name: "Brokerage")
    ira     = create(:account, name: "Roth IRA", tax_treatment: Account::TaxTreatment::RothIra)
    vti     = create(:security, ticker: "VTI")
    create(:position_snapshot, account: taxable, security: vti, asset_class: "Equity",
                               quantity: 70, price: 100, market_value: 7_000, cost_basis: 6_000)
    create(:investment_lot, account: taxable, security: vti, quantity: 40, cost_basis: 4_400,
                            acquired_date: 2.years.ago.to_date)
    create(:investment_lot, account: taxable, security: vti, quantity: 30, cost_basis: 1_600,
                            acquired_date: 3.years.ago.to_date)
    create(:investment_transaction, account: ira, security: vti, trade_date: 5.days.ago.to_date,
                                    transaction_type: create(:transaction_type, :purchase))
    create(:position_snapshot, account: ira, security: create(:security, ticker: "BND"),
                               asset_class: "Fixed Income", quantity: 30, price: 100, market_value: 3_000)
  end

  let(:targets) { AllocationTarget.create!(targets: { "Equity" => 50, "Fixed Income" => 50 }) }

  path "/api/v1/allocation" do
    get "Target mix and drift per asset class" do
      tags "Allocation"
      produces "application/json"

      response "200", "allocation with targets" do
        schema "$ref" => "#/components/schemas/AllocationData"
        before { portfolio && targets }
        run_test! do |response|
          body = response.parsed_body
          expect(body["out_of_band_count"]).to eq(2)
          expect(body["classes"].find { |c| c["asset_class"] == "Equity" })
            .to include("current_pct" => 70.0, "target_pct" => 50.0, "drift_pct" => 20.0, "drift_value" => 2_000.0)
        end
      end

      response "200", "allocation before targets are set" do
        schema "$ref" => "#/components/schemas/AllocationData"
        before { portfolio }
        run_test! do |response|
          expect(response.parsed_body).to include("targets_set" => false, "drift_band_pct" => 5.0, "targets" => [])
        end
      end

      response "401", "unauthorized" do
        schema "$ref" => "#/components/schemas/Error"
        let(:Authorization) { "Bearer invalid" }
        run_test!
      end
    end
  end

  path "/api/v1/allocation/targets" do
    put "Replace the target mix" do
      tags "Allocation"
      consumes "application/json"
      produces "application/json"
      description "Targets must add up to 100%. Saving a mix restarts drift alerts."
      parameter name: :body, in: :body, schema: {
        type: :object,
        properties: {
          targets: {
            type: :array,
            items: {
              type: :object,
              properties: { asset_class: { type: :string }, target_pct: { type: :number } },
              required: %w[asset_class target_pct]
            }
          },
          drift_band_pct: { type: :number, description: "Default 5 percentage points" }
        },
        required: %w[targets]
      }

      response "200", "targets saved" do
        schema "$ref" => "#/components/schemas/AllocationData"
        let(:body) do
          { targets: [ { asset_class: "Equity", target_pct: 60 }, { asset_class: "Fixed Income", target_pct: 40 } ],
            drift_band_pct: 3 }
        end
        before { portfolio }
        run_test! do |response|
          expect(response.parsed_body).to include("targets_set" => true, "drift_band_pct" => 3.0)
          expect(AllocationTarget.first.target_map).to eq("Equity" => 60.0, "Fixed Income" => 40.0)
        end
      end

      response "422", "targets don't add up to 100%" do
        schema "$ref" => "#/components/schemas/ValidationErrors"
        let(:body) { { targets: [ { asset_class: "Equity", target_pct: 60 } ] } }
        run_test! do |response|
          expect(response.parsed_body["error"]).to include("must add up to 100%")
        end
      end
    end

    delete "Clear the target mix" do
      tags "Allocation"
      produces "application/json"

      response "200", "targets cleared" do
        schema "$ref" => "#/components/schemas/AllocationData"
        before { targets }
        run_test! do |response|
          expect(response.parsed_body["targets_set"]).to be(false)
          expect(AllocationTarget.count).to eq(0)
        end
      end
    end
  end

  path "/api/v1/allocation/plan" do
    get "Tax-aware rebalance suggestion" do
      tags "Allocation"
      produces "application/json"
      description "Advice only: Fin never places trades."
      parameter name: :new_cash, in: :query, type: :number, required: false,
                description: "New money to invest; underweight classes are bought with it before anything is sold"

      response "200", "rebalance plan" do
        schema "$ref" => "#/components/schemas/RebalancePlan"
        before { portfolio && targets }
        run_test! do |response|
          body = response.parsed_body
          expect(body["status"]).to eq("rebalance")
          sell = body["trades"].find { |t| t["action"] == "sell" }
          # The 40-share lot is at a loss (110/share basis), so its first 20
          # shares fund the sell; VTI was bought five days ago, so the loss
          # is flagged.
          expect(sell["lots"].sole).to include("gain" => -200.0, "term" => "long", "quantity" => 20.0)
          expect(sell["wash_sale"]).to include("source" => "recent_purchase", "permanent" => true)
        end
      end

      response "200", "plan with new cash" do
        schema "$ref" => "#/components/schemas/RebalancePlan"
        let(:new_cash) { 4_000 }
        before { portfolio && targets }
        run_test! do |response|
          body = response.parsed_body
          expect(body["trades"].map { |t| t["action"] }.uniq).to eq([ "buy" ])
          expect(body["totals"]).to include("buys" => 4_000.0, "sells" => 0.0)
        end
      end

      response "400", "invalid new cash" do
        schema "$ref" => "#/components/schemas/Error"
        let(:new_cash) { "lots" }
        run_test!
      end
    end
  end
end
