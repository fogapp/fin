require "rails_helper"

RSpec.describe "MCP endpoint", type: :request do
  let(:token)   { create(:api_token) }
  let(:headers) { { "Authorization" => "Bearer #{token.raw_token}", "CONTENT_TYPE" => "application/json" } }

  def rpc(method, params = nil, id: 1)
    { jsonrpc: "2.0", id: id, method: method, params: params }.compact.to_json
  end

  describe "authentication" do
    it "returns 401 without a token" do
      post "/mcp", params: rpc("tools/list")
      expect(response).to have_http_status(:unauthorized)
    end

    it "returns 401 for an invalid token" do
      post "/mcp", params: rpc("tools/list"), headers: headers.merge("Authorization" => "Bearer nope")
      expect(response).to have_http_status(:unauthorized)
    end
  end

  describe "transport" do
    it "rejects GET and DELETE with 405" do
      get "/mcp", headers: headers
      expect(response).to have_http_status(:method_not_allowed)

      delete "/mcp", headers: headers
      expect(response).to have_http_status(:method_not_allowed)
    end

    it "answers the initialize handshake" do
      post "/mcp", params: rpc("initialize", {
        protocolVersion: "2025-06-18",
        capabilities: {},
        clientInfo: { name: "spec", version: "0" }
      }), headers: headers

      expect(response).to have_http_status(:ok)
      body = response.parsed_body
      expect(body.dig("result", "serverInfo", "name")).to eq("fin")
      expect(body.dig("result", "capabilities")).to include("tools")
    end

    # The stateless lifecycle (MCP 2026-07-28): no initialize handshake, each
    # request carries its protocol version and client capabilities in _meta.
    # A fresh MCP::Server per request is exactly that model.
    it "serves a stateless request that carries its envelope in _meta" do
      create(:account)
      post "/mcp", params: rpc("tools/call", {
        name: "list_accounts",
        arguments: {},
        _meta: {
          "io.modelcontextprotocol/protocolVersion" => "2026-07-28",
          "io.modelcontextprotocol/clientCapabilities" => {}
        }
      }), headers: headers

      expect(response).to have_http_status(:ok)
      result = response.parsed_body["result"]
      expect(result["isError"]).to be(false)
      expect(JSON.parse(result.dig("content", 0, "text"))).not_to be_empty
    end

    it "returns 202 with no body for notifications" do
      post "/mcp", params: { jsonrpc: "2.0", method: "notifications/initialized" }.to_json, headers: headers
      expect(response).to have_http_status(:accepted)
      expect(response.body).to be_blank
    end
  end

  describe "tools/list" do
    it "lists the read-only household tools" do
      post "/mcp", params: rpc("tools/list"), headers: headers

      names = response.parsed_body.dig("result", "tools").map { |t| t["name"] }
      expect(names).to contain_exactly(
        "list_accounts", "search_transactions", "get_net_worth",
        "get_cashflow", "get_budget", "get_dashboard"
      )
      annotations = response.parsed_body.dig("result", "tools").map { |t| t.dig("annotations", "readOnlyHint") }
      expect(annotations).to all(be(true))
    end
  end

  describe "tools/call" do
    it "returns accounts as a JSON text block" do
      account = create(:account)

      post "/mcp", params: rpc("tools/call", { name: "list_accounts", arguments: {} }), headers: headers

      result = response.parsed_body["result"]
      expect(result["isError"]).to be(false)
      rows = JSON.parse(result.dig("content", 0, "text"))
      expect(rows.map { |r| r["id"] }).to include(account.id)
    end

    describe "account groups" do
      let(:checking) { create(:account, account_type: "Checking", balance: 1_000, balance_usd: 1_000) }
      let(:savings)  { create(:account, account_type: "Savings",  balance: 5_000, balance_usd: 5_000) }
      let!(:group)   { AccountGroups::Save.call(AccountGroup.new, name: "Everyday", account_ids: [ checking.id ]) }

      def call(name, arguments = {})
        post "/mcp", params: rpc("tools/call", { name: name, arguments: arguments }), headers: headers
        response.parsed_body["result"]
      end

      it "lists each account's groups" do
        savings
        rows = JSON.parse(call("list_accounts").dig("content", 0, "text")).index_by { |r| r["id"] }

        expect(rows[checking.id]["account_groups"]).to eq([ { "id" => group.id, "name" => "Everyday" } ])
        expect(rows[savings.id]["account_groups"]).to eq([])
      end

      it "narrows get_net_worth to a group and breaks the whole down by group" do
        savings
        whole = JSON.parse(call("get_net_worth").dig("content", 0, "text"))
        expect(whole.dig("stats", "net_worth")).to eq(6_000.0)
        expect(whole["account_groups"].sole).to include("name" => "Everyday", "value" => 1_000.0)

        scoped = JSON.parse(call("get_net_worth", { account_group_id: group.id }).dig("content", 0, "text"))
        expect(scoped.dig("stats", "net_worth")).to eq(1_000.0)
      end

      it "answers an unknown group with a tool error" do
        result = call("get_net_worth", { account_group_id: SecureRandom.uuid })
        expect(result["isError"]).to be(true)
      end
    end

    it "filters transactions by description and honors the limit" do
      create(:cash_transaction, description: "Blue Bottle Coffee", amount: -6.5)
      create(:cash_transaction, description: "Paycheck", amount: 2500)

      post "/mcp", params: rpc("tools/call", {
        name: "search_transactions",
        arguments: { description: "coffee", limit: 10 }
      }), headers: headers

      rows = JSON.parse(response.parsed_body.dig("result", "content", 0, "text"))
      expect(rows.length).to eq(1)
      expect(rows.first["description"]).to eq("Blue Bottle Coffee")
    end

    it "adds allocation drift to the dashboard" do
      create(:position_snapshot, asset_class: "Equity", market_value: 8_000)
      create(:position_snapshot, asset_class: "Fixed Income", market_value: 2_000)
      AllocationTarget.create!(targets: { "Equity" => 60, "Fixed Income" => 40 })

      post "/mcp", params: rpc("tools/call", { name: "get_dashboard", arguments: {} }), headers: headers

      body = JSON.parse(response.parsed_body.dig("result", "content", 0, "text"))
      expect(body).to have_key("allocation")
      # Still one payload for an MCP client, though REST serves the chart apart.
      expect(body["portfolio_chart"]).to be_a(Hash)
      expect(body.dig("allocation_drift", "out_of_band_count")).to eq(2)
      expect(body.dig("allocation_drift", "classes").map { |c| [ c["asset_class"], c["drift_pct"] ] })
        .to contain_exactly([ "Equity", 20.0 ], [ "Fixed Income", -20.0 ])
    end

    describe "search_transactions amount filters" do
      def search(arguments)
        post "/mcp", params: rpc("tools/call", { name: "search_transactions", arguments: arguments }), headers: headers
        response.parsed_body["result"]
      end

      def amounts(arguments) = JSON.parse(search(arguments).dig("content", 0, "text")).map { |r| r["amount"] }

      before do
        create(:cash_transaction, amount: -245.00, transaction_date: Date.new(2026, 11, 12))
        create(:cash_transaction, amount: 245.00,  transaction_date: Date.new(2026, 11, 20))
        create(:cash_transaction, amount: -245.10, transaction_date: Date.new(2026, 11, 12))
        create(:cash_transaction, amount: -12.00,  transaction_date: Date.new(2026, 11, 12))
      end

      it "declares amount_abs, amount_abs_min and amount_abs_max as optional numbers" do
        post "/mcp", params: rpc("tools/list"), headers: headers
        tool = response.parsed_body.dig("result", "tools").find { |t| t["name"] == "search_transactions" }

        expect(tool.dig("inputSchema", "properties").slice("amount_abs", "amount_abs_min", "amount_abs_max").values)
          .to all(include("type" => "number"))
        expect(tool.dig("inputSchema", "required").to_a).to be_empty
      end

      it "matches the absolute amount exactly, to the cent" do
        expect(amounts(amount_abs: 245)).to contain_exactly(-245.0, 245.0)
        expect(amounts(amount_abs: 245.0)).to contain_exactly(-245.0, 245.0)
        expect(amounts(amount_abs: 245.1)).to eq([ -245.1 ])
      end

      it "bounds it, and combines with the dates" do
        expect(amounts(amount_abs_min: 100, amount_abs_max: 245.05)).to contain_exactly(-245.0, 245.0)
        expect(amounts(amount_abs: 245, start_date: "2026-11-09", end_date: "2026-11-15")).to eq([ -245.0 ])
      end

      it "serves the same rows as REST, with link, posted and links" do
        txn = CashTransaction.find_by!(amount: -245.10)
        create(:transaction_link, cash_transaction: txn, label: "Receipt")

        row = JSON.parse(search(amount_abs: 245.1).dig("content", 0, "text")).sole
        expect(row).to include("posted" => true, "link" => "http://www.example.com/transactions/#{txn.id}")
        expect(row["links"].sole).to include("label" => "Receipt")
      end

      it "answers a tool error, not a crash, for an amount that is not one" do
        expect(search(amount_abs: -5)).to include("isError" => true)
        expect(search(amount_abs: -5).dig("content", 0, "text")).to eq("amount_abs must be a non-negative amount like 245.00")
        expect(search(amount_abs: "lots")["isError"]).to be(true)
      end
    end

    it "scopes results to the token's household" do
      mine = create(:cash_transaction, description: "Mine")

      other_household = Household.create!(name: "Other")
      Current.set(household: other_household) do
        create(:cash_transaction, description: "Theirs")
      end

      post "/mcp", params: rpc("tools/call", { name: "search_transactions", arguments: {} }), headers: headers

      descriptions = JSON.parse(response.parsed_body.dig("result", "content", 0, "text")).map { |r| r["description"] }
      expect(descriptions).to include("Mine")
      expect(descriptions).not_to include("Theirs")
      expect(descriptions).to include(mine.description)
    end

    it "returns a JSON-RPC error, not a 500, when a tool gets bad input" do
      post "/mcp", params: rpc("tools/call", { name: "get_budget", arguments: { month: "bogus" } }), headers: headers

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body["error"]).to be_present
    end

    it "rejects arguments that violate the input schema" do
      post "/mcp", params: rpc("tools/call", {
        name: "search_transactions", arguments: { limit: "many" }
      }), headers: headers

      result = response.parsed_body["result"]
      expect(result["isError"]).to be(true)
    end
  end
end
