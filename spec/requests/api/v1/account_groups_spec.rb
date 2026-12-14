require "rails_helper"

RSpec.describe "Api::V1::AccountGroups", type: :request do
  let(:token)        { create(:api_token) }
  let(:auth_headers) { { "Authorization" => "Bearer #{token.raw_token}" } }
  let(:ira)          { create(:account, name: "Roth IRA") }
  let(:taxable)      { create(:account, name: "Brokerage") }

  def json_headers = auth_headers.merge("CONTENT_TYPE" => "application/json")

  describe "writes" do
    it "creates, renames, reassigns and deletes a group without touching accounts" do
      post "/api/v1/account_groups", params: { name: "Retirement", account_ids: [ ira.id ] }.to_json, headers: json_headers
      expect(response).to have_http_status(:created)
      id = response.parsed_body["id"]

      patch "/api/v1/account_groups/#{id}", params: { name: "Retirement accounts" }.to_json, headers: json_headers
      expect(response.parsed_body).to include("name" => "Retirement accounts", "account_ids" => [ ira.id ])

      patch "/api/v1/account_groups/#{id}", params: { account_ids: [] }.to_json, headers: json_headers
      expect(response.parsed_body["account_ids"]).to eq([])

      delete "/api/v1/account_groups/#{id}", headers: auth_headers
      expect(response).to have_http_status(:no_content)
      expect(Account.exists?(ira.id)).to be(true)
    end

    it "refuses a read token" do
      read = create(:api_token, scope: "read")
      post "/api/v1/account_groups", params: { name: "Retirement" }.to_json,
                                     headers: { "Authorization" => "Bearer #{read.raw_token}", "CONTENT_TYPE" => "application/json" }
      expect(response).to have_http_status(:forbidden)
      expect(AccountGroup.count).to eq(0)
    end
  end

  describe "household isolation" do
    let(:other)         { create(:household) }
    let(:foreign_group) { Current.set(household: other) { AccountGroup.create!(name: "Theirs") } }

    it "hides another household's groups" do
      foreign_group
      get "/api/v1/account_groups", headers: auth_headers
      expect(response.parsed_body).to eq([])

      patch "/api/v1/account_groups/#{foreign_group.id}", params: { name: "Mine" }.to_json, headers: json_headers
      expect(response).to have_http_status(:not_found)

      delete "/api/v1/account_groups/#{foreign_group.id}", headers: auth_headers
      expect(response).to have_http_status(:not_found)
    end

    it "won't scope a view to another household's group" do
      get "/api/v1/net_worth", params: { account_group_id: foreign_group.id }, headers: auth_headers
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "scoped views" do
    let(:security) { create(:security, ticker: "VTI") }
    let!(:group)   { AccountGroups::Save.call(AccountGroup.new, name: "Retirement", account_ids: [ ira.id ]) }

    before do
      create(:position_snapshot, account: ira,     security: security, quantity: 10, price: 100, market_value: 1_000,
                                 cost_basis: 800, unrealized_gain_loss: 200)
      create(:position_snapshot, account: taxable, security: security, quantity: 30, price: 100, market_value: 3_000,
                                 cost_basis: 2_500, unrealized_gain_loss: 500)
    end

    it "narrows the portfolio to the group's accounts" do
      get "/api/v1/portfolio", headers: auth_headers
      expect(response.parsed_body.dig("summary", "total_value")).to eq(4_000.0)

      get "/api/v1/portfolio", params: { account_group_id: group.id }, headers: auth_headers
      body = response.parsed_body
      expect(body.dig("summary", "total_value")).to eq(1_000.0)
      expect(body["positions"].sole).to include("quantity" => 10.0, "market_value" => 1_000.0, "cost_basis" => 800.0)
    end

    it "narrows net worth, and a membership change reaches the cached response" do
      get "/api/v1/net_worth", params: { account_group_id: group.id }, headers: auth_headers
      expect(response.parsed_body.dig("stats", "investments")).to eq(1_000.0)

      AccountGroups::Save.call(group, account_ids: [ ira.id, taxable.id ])

      get "/api/v1/net_worth", params: { account_group_id: group.id }, headers: auth_headers
      expect(response.parsed_body.dig("stats", "investments")).to eq(4_000.0)
    end

    it "narrows sells and dividends to the group's accounts" do
      sale = TransactionType.find_by(code: "200") || create(:transaction_type, :sale)
      create(:investment_transaction, account: ira,     security: security, transaction_type: sale,
                                      trade_date: 10.days.ago.to_date, quantity: -1, amount_usd: 100)
      create(:investment_transaction, account: taxable, security: security, transaction_type: sale,
                                      trade_date: 10.days.ago.to_date, quantity: -2, amount_usd: 250)

      get "/api/v1/sells", params: { account_group_id: group.id }, headers: auth_headers
      expect(response.parsed_body.dig("totals", "proceeds")).to eq(100.0)
      expect(response.parsed_body.dig("totals", "count")).to eq(1)
    end

    it "answers 404 for an unknown group" do
      get "/api/v1/portfolio/performance", params: { account_group_id: SecureRandom.uuid }, headers: auth_headers
      expect(response).to have_http_status(:not_found)
    end
  end
end
