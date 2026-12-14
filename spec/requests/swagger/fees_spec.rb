require "swagger_helper"

RSpec.describe "Fees", type: :request do
  let(:token)         { create(:api_token) }
  let(:Authorization) { "Bearer #{token.raw_token}" }

  path "/api/v1/fees" do
    get "Fees paid from both ledgers" do
      tags "Cashflow"
      produces "application/json"
      parameter name: :from, in: :query, type: :string, format: :date, required: false,
                description: "Window start (default: the earliest transaction in either ledger, at most ten years back)"
      parameter name: :to, in: :query, type: :string, format: :date, required: false,
                description: "Window end (default: today)"

      response "200", "fees by kind, account and month, with the fee rows" do
        schema "$ref" => "#/components/schemas/FeesData"
        before do
          card = create(:account, name: "Sapphire")
          create(:cash_transaction, account: card, source: "credit_card", transaction_type: "Sale",
                                    description: "FOREIGN TRANSACTION FEE", amount: -4.20,
                                    transaction_date: 1.month.ago.to_date)
          create(:cash_transaction, account: card, source: "credit_card", transaction_type: "Sale",
                                    description: "LATE FEE REVERSAL", amount: 29.00,
                                    transaction_date: 2.weeks.ago.to_date)
          create(:investment_transaction, account: create(:account, name: "Brokerage"),
                                          transaction_type: create(:transaction_type, code: "FEE", category: "Fees"),
                                          description: "Advisory fee", amount_usd: 120,
                                          trade_date: 3.weeks.ago.to_date)
        end

        run_test! do |response|
          body = JSON.parse(response.body)
          expect(body["totals"]).to include("paid" => 124.2, "refunded" => 29.0, "net" => 95.2)
          expect(body["by_kind"].map { |k| k["kind"] }).to include("foreign_transaction", "late", "advisory")
        end
      end

      response "401", "unauthorized" do
        schema "$ref" => "#/components/schemas/Error"
        let(:Authorization) { "Bearer invalid" }
        run_test!
      end
    end
  end
end
