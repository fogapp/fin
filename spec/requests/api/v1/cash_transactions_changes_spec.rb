require "rails_helper"

# GET /api/v1/cash_transactions/changes: the change feed a reader follows
# with a cursor (CashTransactions::ChangeFeed).
RSpec.describe "Api::V1::CashTransactions change feed", type: :request do
  let(:token)   { create(:api_token) }
  let(:headers) { { "Authorization" => "Bearer #{token.raw_token}" } }

  def feed(**params)
    get "/api/v1/cash_transactions/changes", params: params, headers: headers
    expect(response).to have_http_status(:ok)
    response.parsed_body
  end

  def ids(page) = page["transactions"].map { |row| row["id"] }

  # Rows whose updated_at is set outright, so the order under test is known.
  def changed_at(time, **attrs)
    create(:cash_transaction, **attrs).tap { |t| t.update_columns(updated_at: time) }
  end

  let(:t0) { Time.zone.parse("2026-11-12 09:00:00.123456") }

  it "requires a token" do
    get "/api/v1/cash_transactions/changes"
    expect(response).to have_http_status(:unauthorized)
  end

  it "answers an empty page and an empty cursor when there is nothing" do
    expect(feed).to eq("transactions" => [], "cursor" => "")
  end

  it "orders by updated_at, oldest change first, with the id breaking ties" do
    late  = changed_at(t0 + 2.minutes)
    early = changed_at(t0)
    tied  = Array.new(3) { changed_at(t0 + 1.minute) }

    expect(ids(feed)).to eq([ early.id, *tied.map(&:id).sort, late.id ])
  end

  it "serves the standard row, with link, posted and links" do
    txn = create(:cash_transaction, amount: -245.00, description: "LINCOLN ELEMENTARY")
    create(:transaction_link, cash_transaction: txn, label: "Receipt", source_app: "clerk")

    row = feed["transactions"].sole
    get "/api/v1/cash_transactions/#{txn.id}", headers: headers
    expect(row).to eq(response.parsed_body)
    expect(row).to include("id" => txn.id, "amount" => -245.0, "posted" => true,
      "link" => "http://www.example.com/transactions/#{txn.id}")
    expect(row["links"].sole).to include("label" => "Receipt", "app" => "stamp", "source_app" => "clerk")
  end

  describe "the cursor" do
    it "resumes exactly after the last row of the previous page, across tied timestamps" do
      rows = Array.new(5) { changed_at(t0) } + [ changed_at(t0 + 1.second) ]
      expected = rows.first(5).map(&:id).sort + [ rows.last.id ]

      seen = []
      cursor = nil
      4.times do
        page = feed(after: cursor, per: 2)
        seen.concat(ids(page))
        cursor = page["cursor"]
      end

      expect(seen).to eq(expected)
    end

    it "is opaque, and an empty page returns it unchanged" do
      changed_at(t0)
      first = feed
      expect(first["cursor"]).to match(/\A[A-Za-z0-9_-]+\z/)

      again = feed(after: first["cursor"])
      expect(again).to eq("transactions" => [], "cursor" => first["cursor"])
    end

    it "treats an empty after as the beginning" do
      txn = changed_at(t0)
      expect(ids(feed(after: ""))).to eq([ txn.id ])
    end

    it "keeps microseconds, so a row saved in the same second is not skipped or repeated" do
      first  = changed_at(Time.zone.parse("2026-11-12 09:00:00.000001"))
      second = changed_at(Time.zone.parse("2026-11-12 09:00:00.000002"))

      page = feed(per: 1)
      expect(ids(page)).to eq([ first.id ])
      expect(ids(feed(after: page["cursor"]))).to eq([ second.id ])
    end

    it "answers 400 for a cursor it did not issue" do
      [ "not-a-cursor", "!!!", Base64.urlsafe_encode64("v1:abc:def"), Base64.urlsafe_encode64("v2:1:#{SecureRandom.uuid}"),
        Base64.urlsafe_encode64("v1:#{'9' * 30}:#{SecureRandom.uuid}"), "2026-11-12T09:00:00Z" ].each do |bad|
        get "/api/v1/cash_transactions/changes", params: { after: bad }, headers: headers
        expect(response).to have_http_status(:bad_request), "#{bad.inspect} answered #{response.status}"
        expect(response.parsed_body["error"]).to eq("after is not a cursor this feed issued")
      end
    end
  end

  describe "per" do
    before { Array.new(3) { |i| changed_at(t0 + i.seconds) } }

    it "limits the page, and clamps instead of erroring" do
      expect(ids(feed(per: 2)).length).to eq(2)
      expect(ids(feed(per: 0)).length).to eq(1)
      expect(ids(feed(per: -5)).length).to eq(1)
      expect(ids(feed(per: 100_000)).length).to eq(3)
    end

    it "never serves more than 500 rows" do
      now = Time.current
      rows = Array.new(502) do |i|
        { household_id: Current.household.id, source: "bank", amount: -1, transaction_date: Date.current,
          source_row_hash: "feed-bulk-#{i}", created_at: now, updated_at: now }
      end
      CashTransaction.insert_all!(rows)

      expect(ids(feed(per: 1000)).length).to eq(500)
      expect(ids(feed).length).to eq(100)
    end
  end

  describe "what moves a row to the end of the feed" do
    let!(:old)   { changed_at(t0) }
    let!(:newer) { changed_at(t0 + 1.hour) }
    let(:cursor) { feed["cursor"] }

    before { cursor }

    it "an edit" do
      old.update!(memo: "school fees")
      expect(ids(feed(after: cursor))).to eq([ old.id ])
    end

    it "a new transaction" do
      fresh = create(:cash_transaction)
      expect(ids(feed(after: cursor))).to eq([ fresh.id ])
    end

    it "a link being added, which the row then carries" do
      post "/api/v1/cash_transactions/#{old.id}/links", headers: headers, as: :json,
        params: { link: { app: "stamp", label: "Receipt", url: "https://stamp.example/m/1" } }
      expect(response).to have_http_status(:created)

      page = feed(after: cursor)
      expect(ids(page)).to eq([ old.id ])
      expect(page["transactions"].sole["links"].map { |l| l["label"] }).to eq([ "Receipt" ])
    end

    it "a link being removed" do
      link = create(:transaction_link, cash_transaction: old)
      after_add = feed(after: cursor)["cursor"]

      delete "/api/v1/cash_transactions/#{old.id}/links/#{link.id}", headers: headers
      expect(response).to have_http_status(:no_content)

      page = feed(after: after_add)
      expect(ids(page)).to eq([ old.id ])
      expect(page["transactions"].sole["links"]).to eq([])
    end

    it "not a repeated link create, which changes nothing" do
      params = { link: { app: "stamp", label: "Receipt", url: "https://stamp.example/m/1", source_key: "k" } }
      post "/api/v1/cash_transactions/#{old.id}/links", headers: headers, params: params, as: :json
      after_add = feed(after: cursor)["cursor"]

      post "/api/v1/cash_transactions/#{old.id}/links", headers: headers, params: params, as: :json
      expect(response).to have_http_status(:ok)
      expect(ids(feed(after: after_add))).to eq([])
    end
  end

  describe "a deleted transaction" do
    it "stops appearing, with no tombstone, and takes its links with it" do
      keep = changed_at(t0)
      gone = changed_at(t0 + 1.minute)
      link = create(:transaction_link, cash_transaction: gone)
      cursor = feed["cursor"]

      delete "/api/v1/cash_transactions/#{gone.id}", headers: headers
      expect(response).to have_http_status(:no_content)

      expect(feed(after: cursor)["transactions"]).to eq([])
      expect(ids(feed)).to eq([ keep.id ])
      expect(TransactionLink.unscoped.exists?(link.id)).to be(false)
      get "/api/v1/cash_transactions/#{gone.id}", headers: headers
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "posted" do
    it "is false for a row Plaid delivered as pending, and true for everything else" do
      pending_row = create(:cash_transaction, pending: true)
      posted_row  = create(:cash_transaction)

      by_id = feed["transactions"].index_by { |row| row["id"] }
      expect(by_id[pending_row.id]["posted"]).to be(false)
      expect(by_id[posted_row.id]["posted"]).to be(true)
    end

    it "turns true, and the row comes round again, when the charge settles" do
      row = create(:cash_transaction, pending: true)
      cursor = feed["cursor"]

      row.update!(pending: false)
      page = feed(after: cursor)
      expect(page["transactions"].sole).to include("id" => row.id, "posted" => true)
    end
  end

  describe "link" do
    it "is built on the configured address when there is one, not the one the request used" do
      txn = create(:cash_transaction)
      with_env("FIN_WEBAUTHN_ORIGINS" => "https://fin.home.example", "FIN_WEBAUTHN_RP_ID" => nil) do
        expect(feed["transactions"].sole["link"]).to eq("https://fin.home.example/transactions/#{txn.id}")
      end
      with_env("FIN_WEBAUTHN_ORIGINS" => nil, "FIN_WEBAUTHN_RP_ID" => "fin.home.example") do
        expect(feed["transactions"].sole["link"]).to eq("https://fin.home.example/transactions/#{txn.id}")
      end
    end

    it "falls back to the request's own address" do
      txn = create(:cash_transaction)
      with_env("FIN_WEBAUTHN_ORIGINS" => nil, "FIN_WEBAUTHN_RP_ID" => nil) do
        get "/api/v1/cash_transactions/changes", headers: headers.merge("HOST" => "fin.lan:3001")
        expect(response.parsed_body["transactions"].sole["link"]).to eq("http://fin.lan:3001/transactions/#{txn.id}")
      end
    end
  end

  it "stays inside the token's household" do
    mine = create(:cash_transaction)
    other = create(:household)
    theirs = Current.set(household: other) { create(:cash_transaction) }
    Current.set(household: other) { create(:transaction_link, cash_transaction: theirs) }

    expect(ids(feed)).to eq([ mine.id ])

    create(:household_membership, user: Current.user, household: other, role: "member")
    other_headers = { "Authorization" => "Bearer #{create(:api_token, household: other).raw_token}" }
    get "/api/v1/cash_transactions/changes", params: { after: feed["cursor"] }, headers: other_headers
    expect(response.parsed_body["transactions"].map { |row| row["id"] }).to eq([ theirs.id ])
  end

  it "is readable by a read token" do
    create(:cash_transaction)
    reader = create(:api_token, scope: ApiToken::Scope::Read)
    get "/api/v1/cash_transactions/changes", headers: { "Authorization" => "Bearer #{reader.raw_token}" }
    expect(response).to have_http_status(:ok)
  end
end
