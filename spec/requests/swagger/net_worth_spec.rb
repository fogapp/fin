require "swagger_helper"

RSpec.describe "Net Worth", type: :request do
  include WealthFixture

  let(:token)         { create(:api_token) }
  let(:Authorization) { "Bearer #{token.raw_token}" }
  let(:wealth)        { build_wealth_fixture }

  path "/api/v1/net_worth" do
    get "Net worth timeline" do
      tags "Net Worth"
      produces "application/json"
      description "Household net worth over time, reconstructed from account balance snapshots, " \
                  "position-based portfolio history, loan payment replay, real estate valuations, " \
                  "and equity compensation. Credit and loans are negative so liabilities stack below zero."
      parameter name: :range, in: :query, schema: { type: :string, enum: %w[3m ytd 1y all] }, required: false,
                description: "Named window for the series and breakdown (default 1y); ignored when from is given"
      parameter name: :from, in: :query, type: :string, required: false,
                description: "ISO start date of an explicit window (takes precedence over range)"
      parameter name: :to, in: :query, type: :string, required: false,
                description: "ISO end date of an explicit window (default and maximum: today)"
      parameter name: :account_group_id, in: :query, schema: { type: :string, format: :uuid }, required: false,
                description: "Only the accounts in this account group. Unlinked loans, real estate and equity " \
                             "belong to no account, so a group leaves them out."

      response "200", "net worth data" do
        schema "$ref" => "#/components/schemas/NetWorthData"
        before do
          wealth
          AccountGroups::Save.call(AccountGroup.new, name: "Everyday", account_ids: [ wealth.checking.id, wealth.card.id ])
        end
        run_test! do |response|
          row = response.parsed_body["account_groups"].first
          expect(row["account_ids"]).to contain_exactly(wealth.checking.id, wealth.card.id)
        end
      end

      response "404", "unknown account group" do
        schema "$ref" => "#/components/schemas/Error"
        let(:account_group_id) { SecureRandom.uuid }
        run_test!
      end

      response "401", "unauthorized" do
        let(:Authorization) { nil }
        schema "$ref" => "#/components/schemas/Error"
        run_test!
      end
    end
  end
end
