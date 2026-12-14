require "rails_helper"

# A token's scope is enforced in one place, ApiTokenAuthentication, for the
# REST API and the MCP endpoint alike.
RSpec.describe "API token scope", type: :request do
  let(:read)    { create(:api_token, name: "reader", scope: ApiToken::Scope::Read) }
  let(:full)    { create(:api_token, name: "writer") }
  let(:headers) { { "Authorization" => "Bearer #{read.raw_token}" } }

  def rpc(method, params = nil, id: 1)
    { jsonrpc: "2.0", id: id, method: method, params: params }.compact.to_json
  end

  it "defaults to full, which does whatever its user can" do
    expect(full.scope).to eq(ApiToken::Scope::Full)
    expect(full).not_to be_read_only

    post "/api/v1/api_tokens", params: { name: "another" }, headers: { "Authorization" => "Bearer #{full.raw_token}" }, as: :json
    expect(response).to have_http_status(:created)
    expect(response.parsed_body["scope"]).to eq("full")
  end

  it "lets a read token GET" do
    get "/api/v1/me", headers: headers
    expect(response).to have_http_status(:ok)

    get "/api/v1/net_worth", headers: headers
    expect(response).to have_http_status(:ok)
  end

  it "refuses a read token anything but a read, with a sentence" do
    {
      post:   [ "/api/v1/api_tokens", { name: "x" } ],
      patch:  [ "/api/v1/preferences", { theme: "dark" } ],
      put:    [ "/api/v1/preferences", { theme: "dark" } ],
      delete: [ "/api/v1/api_tokens/#{read.id}", nil ]
    }.each do |verb, (path, body)|
      public_send(verb, path, params: body, headers: headers, as: :json)
      expect(response).to have_http_status(:forbidden), "#{verb} #{path} answered #{response.status}"
      expect(response.parsed_body["error"]).to eq("This token can only read Fin, not change it.")
    end
    expect(ApiToken.unscoped.where(name: "x")).not_to exist
    expect(ApiToken.unscoped.exists?(read.id)).to be(true)
  end

  it "lets a read token use the MCP tools, which all read" do
    post "/mcp", params: rpc("tools/list"), headers: headers.merge("CONTENT_TYPE" => "application/json")
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.dig("result", "tools")).to be_present
  end

  # filing: everything read may do, plus attaching links to transactions as
  # its app and removing the links that app attached. Nothing else.
  describe "a filing token" do
    let(:filing)  { create(:api_token, name: "fog: clerk", scope: ApiToken::Scope::Filing, app: "clerk") }
    let(:headers) { { "Authorization" => "Bearer #{filing.raw_token}" } }
    let(:full_headers) { { "Authorization" => "Bearer #{full.raw_token}" } }
    let(:txn)     { create(:cash_transaction) }
    let(:links)   { "/api/v1/cash_transactions/#{txn.id}/links" }
    let(:link)    { { app: "stamp", label: "Receipt", url: "https://stamp.example/m/1", source_key: "receipt:1" } }
    let(:refusal) { "This token can only read Fin and attach links to transactions, not change anything else." }

    it "cannot exist without an app, and the app must be an app name" do
      expect(build(:api_token, scope: ApiToken::Scope::Filing)).not_to be_valid
      expect(build(:api_token, scope: ApiToken::Scope::Filing, app: "Not An App")).not_to be_valid
      expect(build(:api_token, scope: ApiToken::Scope::Filing, app: "clerk")).to be_valid
      expect(build(:api_token)).to be_valid
    end

    it "reads whatever a read token reads" do
      [ "/api/v1/me", "/api/v1/net_worth", "/api/v1/cash_transactions", "/api/v1/cash_transactions/changes",
        "/api/v1/cash_transactions/#{txn.id}", links, "/api/v1/accounts" ].each do |path|
        get path, headers: headers
        expect(response).to have_http_status(:ok), "GET #{path} answered #{response.status}"
      end
    end

    it "uses the MCP tools, which all read" do
      post "/mcp", params: rpc("tools/call", { name: "search_transactions", arguments: {} }),
        headers: headers.merge("CONTENT_TYPE" => "application/json")
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body.dig("result", "isError")).to be(false)
    end

    it "attaches a link, as its app whatever the request says" do
      post links, params: { link: link.merge(source_app: "hub") }, headers: headers, as: :json

      expect(response).to have_http_status(:created)
      expect(response.parsed_body["source_app"]).to eq("clerk")
      expect(TransactionLink.sole).to have_attributes(source_app: "clerk", created_by: filing.user)

      post links, params: { link: link }, headers: headers, as: :json
      expect(response).to have_http_status(:ok)
    end

    it "removes a link its own app attached" do
      mine = create(:transaction_link, cash_transaction: txn, source_app: "clerk")
      delete "#{links}/#{mine.id}", headers: headers
      expect(response).to have_http_status(:no_content)
      expect(TransactionLink.exists?(mine.id)).to be(false)
    end

    it "cannot remove a link another app or a person added" do
      {
        "another app's"              => create(:transaction_link, cash_transaction: txn, source_app: "hub"),
        "a person's"                 => create(:transaction_link, cash_transaction: txn, source_app: nil),
        "one pointing into its app"  => create(:transaction_link, cash_transaction: txn, source_app: nil, app: "clerk")
      }.each do |whose, other|
        delete "#{links}/#{other.id}", headers: headers
        expect(response).to have_http_status(:forbidden), "deleting #{whose} link answered #{response.status}"
        expect(response.parsed_body["error"]).to eq("This token can only remove the links clerk added.")
        expect(TransactionLink.exists?(other.id)).to be(true)
      end
    end

    it "cannot write anything else" do
      tag = create(:tag)
      mine = create(:transaction_link, cash_transaction: txn, source_app: "clerk")
      {
        [ :post,   "/api/v1/api_tokens" ]                                   => { name: "escalate" },
        [ :post,   "/api/v1/cash_transactions" ]                            => { source: "bank", amount: 1, transaction_date: "2026-11-12", source_row_hash: "x" },
        [ :patch,  "/api/v1/cash_transactions/#{txn.id}" ]                  => { memo: "mine now" },
        [ :put,    "/api/v1/cash_transactions/#{txn.id}" ]                  => { memo: "mine now" },
        [ :delete, "/api/v1/cash_transactions/#{txn.id}" ]                  => nil,
        [ :post,   "/api/v1/cash_transactions/#{txn.id}/add_tag" ]          => { tag_id: tag.id },
        [ :delete, "/api/v1/cash_transactions/#{txn.id}/remove_tag?tag_id=#{tag.id}" ] => nil,
        [ :post,   "/api/v1/cash_transactions/bulk_update" ]                => { ids: [ txn.id ], tag_ids: [ tag.id ] },
        [ :post,   "/api/v1/cash_transactions/filter" ]                     => { conditions: [] },
        [ :patch,  "#{links}/#{mine.id}" ]                                  => { link: { label: "edited" } },
        [ :post,   "/api/v1/tags" ]                                         => { name: "x" },
        [ :post,   "/api/v1/merchants" ]                                    => { name: "x" },
        [ :patch,  "/api/v1/preferences" ]                                  => { theme: "dark" },
        [ :delete, "/api/v1/api_tokens/#{filing.id}" ]                      => nil,
        [ :post,   "/api/v1/transfers/scan" ]                               => nil,
        [ :post,   "/api/v1/backups/keys" ]                                 => nil
      }.each do |(verb, path), body|
        public_send(verb, path, params: body, headers: headers, as: :json)
        # PATCH on a link has no route; everything else must be the scope's refusal.
        if path.start_with?(links) && verb == :patch
          expect(response.status).to be_in([ 403, 404 ]), "#{verb} #{path} answered #{response.status}"
        else
          expect(response).to have_http_status(:forbidden), "#{verb} #{path} answered #{response.status}"
          expect(response.parsed_body["error"]).to eq(refusal)
        end
      end

      expect(txn.reload).to have_attributes(memo: nil, tags: [])
      expect(CashTransaction.count).to eq(1)
      expect(ApiToken.unscoped.exists?(filing.id)).to be(true)
      expect(mine.reload.label).to eq("Receipt from Lincoln Elementary")
    end

    it "is held to its household" do
      theirs = Current.set(household: create(:household)) { create(:cash_transaction) }
      post "/api/v1/cash_transactions/#{theirs.id}/links", params: { link: link }, headers: headers, as: :json
      expect(response).to have_http_status(:not_found)
    end

    it "leaves a read token unable to attach or remove links" do
      reader = { "Authorization" => "Bearer #{read.raw_token}" }
      mine = create(:transaction_link, cash_transaction: txn)

      post links, params: { link: link }, headers: reader, as: :json
      expect(response).to have_http_status(:forbidden)
      delete "#{links}/#{mine.id}", headers: reader
      expect(response).to have_http_status(:forbidden)
      expect(response.parsed_body["error"]).to eq("This token can only read Fin, not change it.")
      expect(txn.transaction_links.count).to eq(1)
    end

    it "leaves a full token able to remove anyone's link" do
      theirs = create(:transaction_link, cash_transaction: txn, source_app: "clerk")
      delete "#{links}/#{theirs.id}", headers: full_headers
      expect(response).to have_http_status(:no_content)
    end

    it "is listed with its scope and app" do
      filing
      get "/api/v1/api_tokens", headers: full_headers
      row = response.parsed_body.find { |t| t["name"] == "fog: clerk" }
      expect(row).to include("scope" => "filing", "app" => "clerk")
    end
  end

  it "lists the scope with each token" do
    read
    get "/api/v1/api_tokens", headers: { "Authorization" => "Bearer #{full.raw_token}" }
    scopes = response.parsed_body.to_h { |t| [ t["name"], t["scope"] ] }
    expect(scopes).to include("reader" => "read", "writer" => "full")
  end
end
