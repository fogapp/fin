require "rails_helper"

# /api/v1/cash_transactions/:id/links: a transaction's links to its
# paperwork in other apps (TransactionLink, TransactionLinks::Add/Remove).
RSpec.describe "Api::V1::TransactionLinks", type: :request do
  let(:token)   { create(:api_token) }
  let(:headers) { { "Authorization" => "Bearer #{token.raw_token}" } }
  let(:txn)     { create(:cash_transaction, amount: -245.00, description: "LINCOLN ELEMENTARY") }
  let(:path)    { "/api/v1/cash_transactions/#{txn.id}/links" }

  let(:valid) do
    { app: "stamp", kind: "message", external_id: "msg-81", label: "Receipt from Lincoln Elementary",
      url: "https://stamp.home.example/messages/msg-81", source_key: "receipt:msg-81" }
  end

  def attach(link = valid, to: path, with: headers)
    post to, params: { link: link }, headers: with, as: :json
  end

  def json = response.parsed_body

  describe "POST" do
    it "attaches a link and answers 201 with exactly the link's JSON" do
      attach

      expect(response).to have_http_status(:created)
      link = TransactionLink.sole
      expect(json).to eq(
        "id" => link.id, "app" => "stamp", "kind" => "message", "external_id" => "msg-81",
        "label" => "Receipt from Lincoln Elementary", "url" => "https://stamp.home.example/messages/msg-81",
        "source_app" => nil, "created_at" => link.created_at.as_json
      )
      expect(link).to have_attributes(cash_transaction_id: txn.id, household_id: txn.household_id,
        source_key: "receipt:msg-81", created_by: Current.user)
    end

    it "needs only app, label and url" do
      attach({ app: "hub", label: "Entry", url: "http://hub.lan/entries/4" })
      expect(response).to have_http_status(:created)
      expect(json).to include("kind" => nil, "external_id" => nil, "source_app" => nil)
    end

    it "trims what it stores" do
      attach(valid.merge(label: "  Receipt  ", source_key: "  "))
      expect(json["label"]).to eq("Receipt")
      expect(TransactionLink.sole.source_key).to be_nil
    end

    it "does not take source_app from the request" do
      attach(valid.merge(source_app: "hub"))
      expect(response).to have_http_status(:created)
      expect(json["source_app"]).to be_nil
    end

    it "answers 400 without a link object" do
      post path, params: {}, headers: headers, as: :json
      expect(response).to have_http_status(:bad_request)
    end

    it "answers 404 for a transaction that is not there, or is another household's" do
      attach(to: "/api/v1/cash_transactions/#{SecureRandom.uuid}/links")
      expect(response).to have_http_status(:not_found)

      theirs = Current.set(household: create(:household)) { create(:cash_transaction) }
      attach(to: "/api/v1/cash_transactions/#{theirs.id}/links")
      expect(response).to have_http_status(:not_found)
      expect(TransactionLink.unscoped.count).to eq(0)
    end

    describe "validation" do
      {
        "an app that is not an app name"  => [ { app: "Stamp Mail" },                "App is not an app name" ],
        "an app with a trailing hyphen"   => [ { app: "stamp-" },                    "App is not an app name" ],
        "no app"                          => [ { app: nil },                         "App can't be blank" ],
        "an empty label"                  => [ { label: "   " },                     "Label can't be blank" ],
        "a label over 200 characters"     => [ { label: "x" * 201 },                 "Label is too long (maximum is 200 characters)" ],
        "a url that is not http(s)"       => [ { url: "javascript:alert(1)" },       "Url must be an http(s) address" ],
        "an ftp url"                      => [ { url: "ftp://files.example/r.pdf" }, "Url must be an http(s) address" ],
        "a url with no host"              => [ { url: "https:///nowhere" },          "Url must be an http(s) address" ],
        "a url that does not parse"       => [ { url: "https://exa mple.com/x" },    "Url must be an http(s) address" ],
        "no url"                          => [ { url: "" },                          "Url can't be blank" ]
      }.each do |what, (change, message)|
        it "refuses #{what} with 422" do
          attach(valid.merge(change))

          expect(response).to have_http_status(:unprocessable_content)
          expect(json["errors"]).to include(message)
          expect(json["error"]).to eq(json["errors"].first)
          expect(TransactionLink.count).to eq(0)
        end
      end

      it "takes a label of exactly 200 characters" do
        attach(valid.merge(label: "x" * 200))
        expect(response).to have_http_status(:created)
      end
    end

    describe "the cap" do
      it "refuses the twenty-first link on one transaction, and only that one" do
        create_list(:transaction_link, 20, cash_transaction: txn)

        attach
        expect(response).to have_http_status(:unprocessable_content)
        expect(json["error"]).to eq("A transaction can carry at most 20 links")
        expect(txn.transaction_links.count).to eq(20)

        other = create(:cash_transaction)
        attach(to: "/api/v1/cash_transactions/#{other.id}/links")
        expect(response).to have_http_status(:created)
      end

      it "still answers a repeat at the cap with the existing link" do
        attach
        create_list(:transaction_link, 19, cash_transaction: txn)

        attach
        expect(response).to have_http_status(:ok)
      end
    end

    describe "idempotency on (source_app, source_key)" do
      it "answers a repeat with 200 and the link made the first time, unchanged" do
        attach
        first = json

        attach(valid.merge(label: "A different label", url: "https://elsewhere.example/x"))
        expect(response).to have_http_status(:ok)
        expect(json).to eq(first)
        expect(TransactionLink.count).to eq(1)
      end

      it "makes a new link each time when there is no source_key" do
        2.times { attach(valid.except(:source_key)) }
        expect(response).to have_http_status(:created)
        expect(TransactionLink.count).to eq(2)
      end

      it "keeps one app's keys apart from another's, and from a person's" do
        clerk = create(:api_token, scope: ApiToken::Scope::Filing, app: "clerk")
        hub   = create(:api_token, scope: ApiToken::Scope::Filing, app: "hub")

        attach
        attach(with: { "Authorization" => "Bearer #{clerk.raw_token}" })
        expect(response).to have_http_status(:created)
        attach(with: { "Authorization" => "Bearer #{hub.raw_token}" })
        expect(response).to have_http_status(:created)
        attach(with: { "Authorization" => "Bearer #{clerk.raw_token}" })
        expect(response).to have_http_status(:ok)

        expect(TransactionLink.order(:created_at).pluck(:source_app)).to eq([ nil, "clerk", "hub" ])
      end

      it "answers 409 when the key already names a link on another transaction" do
        attach
        other = create(:cash_transaction)

        attach(to: "/api/v1/cash_transactions/#{other.id}/links")
        expect(response).to have_http_status(:conflict)
        expect(json["error"]).to include("receipt:msg-81").and include(txn.id)
        expect(other.transaction_links.count).to eq(0)
      end

      it "keeps one household's keys apart from another's" do
        attach
        other = create(:household)
        create(:household_membership, user: Current.user, household: other, role: "admin")
        theirs = Current.set(household: other) { create(:cash_transaction) }

        attach(to: "/api/v1/cash_transactions/#{theirs.id}/links",
          with: { "Authorization" => "Bearer #{create(:api_token, household: other).raw_token}" })
        expect(response).to have_http_status(:created)
      end
    end

    it "records the link on the activity timeline, against the transaction" do
      attach

      entry = ActivityEntry.find_by!(source: "transaction_link")
      expect(entry).to have_attributes(event: "link.added", subject: txn)
      expect(entry.summary).to eq(
        "Test User linked LINCOLN ELEMENTARY (#{txn.transaction_date}, -245.00) to stamp: Receipt from Lincoln Elementary"
      )
      expect(entry.payload).to include("app" => "stamp", "url" => valid[:url], "link_id" => json["id"], "source_app" => nil)

      expect { attach }.not_to change(ActivityEntry.where(source: "transaction_link"), :count)
    end

    it "moves the transaction's updated_at" do
      txn.update_columns(updated_at: 1.day.ago)
      expect { attach }.to change { txn.reload.updated_at }
    end

    it "publishes nothing to the workflow engine" do
      txn
      expect(Workflows::Events).not_to receive(:publish)
      attach
      delete "#{path}/#{json['id']}", headers: headers
    end
  end

  describe "GET" do
    it "lists the transaction's links, oldest first" do
      newer = create(:transaction_link, cash_transaction: txn, label: "Hub entry", app: "hub", created_at: 1.minute.ago)
      older = create(:transaction_link, cash_transaction: txn, label: "Receipt", created_at: 1.hour.ago)
      create(:transaction_link)

      get path, headers: headers
      expect(response).to have_http_status(:ok)
      expect(json.map { |l| l["id"] }).to eq([ older.id, newer.id ])
      expect(json.first.keys).to match_array(%w[id app kind external_id label url source_app created_at])
    end

    it "answers 404 for another household's transaction" do
      theirs = Current.set(household: create(:household)) { create(:transaction_link) }
      get "/api/v1/cash_transactions/#{theirs.cash_transaction_id}/links", headers: headers
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "DELETE" do
    let!(:link) { create(:transaction_link, cash_transaction: txn, source_app: "clerk") }

    it "removes the link, moves the transaction, and says so on the timeline" do
      txn.update_columns(updated_at: 1.day.ago)

      expect { delete "#{path}/#{link.id}", headers: headers }.to change { txn.reload.updated_at }
      expect(response).to have_http_status(:no_content)
      expect(TransactionLink.exists?(link.id)).to be(false)
      entry = ActivityEntry.find_by!(source: "transaction_link", event: "link.removed")
      expect(entry.subject).to eq(txn)
      expect(entry.summary).to start_with("Test User removed the link from LINCOLN ELEMENTARY")
    end

    it "answers 404 for a link of another transaction, or one that is gone" do
      elsewhere = create(:transaction_link)
      delete "#{path}/#{elsewhere.id}", headers: headers
      expect(response).to have_http_status(:not_found)
      expect(TransactionLink.exists?(elsewhere.id)).to be(true)

      delete "#{path}/#{link.id}", headers: headers
      delete "#{path}/#{link.id}", headers: headers
      expect(response).to have_http_status(:not_found)
    end

    it "frees the source_key for a new link" do
      attach
      delete "#{path}/#{json['id']}", headers: headers
      attach
      expect(response).to have_http_status(:created)
    end
  end

  describe "in the transaction row" do
    it "serializes links on index and show, and after an edit" do
      attach
      link = json

      get "/api/v1/cash_transactions/#{txn.id}", headers: headers
      expect(json["links"]).to eq([ link ])
      expect(json).to include("posted" => true, "link" => "http://www.example.com/transactions/#{txn.id}")

      get "/api/v1/cash_transactions", headers: headers
      expect(json.sole["links"]).to eq([ link ])

      patch "/api/v1/cash_transactions/#{txn.id}", params: { memo: "fees" }, headers: headers, as: :json
      expect(json["links"]).to eq([ link ])
    end

    it "loads every row's links in one query" do
      3.times { create(:transaction_link, cash_transaction: create(:cash_transaction)) }
      get "/api/v1/cash_transactions", headers: headers
      expect { get "/api/v1/cash_transactions", headers: headers }.to issue_at_most(10).queries
      expect(json.map { |row| row["links"].length }).to eq([ 1, 1, 1 ])
    end
  end
end
