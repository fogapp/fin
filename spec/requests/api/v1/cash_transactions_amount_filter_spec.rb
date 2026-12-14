require "rails_helper"

# amount_abs / amount_abs_min / amount_abs_max: filters on the absolute
# value of amount, so a caller matching a receipt for 245.00 need not know
# Fin stores spend as negative.
RSpec.describe "Api::V1::CashTransactions amount filters", type: :request do
  let(:token)   { create(:api_token) }
  let(:headers) { { "Authorization" => "Bearer #{token.raw_token}" } }

  def amounts(params)
    get "/api/v1/cash_transactions", params: params, headers: headers
    expect(response).to have_http_status(:ok)
    response.parsed_body.map { |row| row["amount"] }
  end

  before do
    create(:cash_transaction, amount: -245.00, transaction_date: Date.new(2026, 11, 12), description: "LINCOLN ELEMENTARY")
    create(:cash_transaction, amount: 245.00,  transaction_date: Date.new(2026, 11, 20), description: "REFUND")
    create(:cash_transaction, amount: -245.01, transaction_date: Date.new(2026, 11, 12))
    create(:cash_transaction, amount: -244.99, transaction_date: Date.new(2026, 11, 12))
    create(:cash_transaction, amount: -24.50,  transaction_date: Date.new(2026, 11, 12))
    create(:cash_transaction, amount: -1200.00, transaction_date: Date.new(2026, 10, 1))
  end

  describe "amount_abs" do
    it "matches the absolute value exactly, whichever way the money went" do
      expect(amounts(amount_abs: "245.00")).to contain_exactly(-245.0, 245.0)
    end

    it "is exact to the cent" do
      expect(amounts(amount_abs: "245.01")).to eq([ -245.01 ])
      expect(amounts(amount_abs: "244.99")).to eq([ -244.99 ])
      expect(amounts(amount_abs: "245.005")).to be_empty
    end

    it "reads 245, 245.0 and 245.00 as the same amount" do
      expect(amounts(amount_abs: "245")).to contain_exactly(-245.0, 245.0)
      expect(amounts(amount_abs: "245.0")).to contain_exactly(-245.0, 245.0)
    end

    it "does not lose cents to floating point" do
      create(:cash_transaction, amount: -0.30)
      create(:cash_transaction, amount: -1234567.89)
      expect(amounts(amount_abs: "0.3")).to eq([ -0.3 ])
      expect(amounts(amount_abs: "1234567.89")).to eq([ -1234567.89 ])
    end
  end

  describe "amount_abs_min and amount_abs_max" do
    it "bound the absolute value inclusively" do
      expect(amounts(amount_abs_min: "245")).to contain_exactly(-245.0, 245.0, -245.01, -1200.0)
      expect(amounts(amount_abs_max: "244.99")).to contain_exactly(-244.99, -24.5)
      expect(amounts(amount_abs_min: "244.99", amount_abs_max: "245.00")).to contain_exactly(-244.99, -245.0, 245.0)
    end

    it "answer nothing, not an error, when the range is empty" do
      expect(amounts(amount_abs_min: "300", amount_abs_max: "200")).to be_empty
    end
  end

  it "combines with the date window and the other filters" do
    around_the_twelfth = { amount_abs: "245.00", from: "2026-11-09", to: "2026-11-15" }
    expect(amounts(around_the_twelfth)).to eq([ -245.0 ])
    expect(amounts(amount_abs: "245.00", start_date: "2026-11-16")).to eq([ 245.0 ])
    expect(amounts(amount_abs: "245.00", description: "refund")).to eq([ 245.0 ])
    expect(amounts(amount_abs_min: "1000", end_date: "2026-10-31")).to eq([ -1200.0 ])
  end

  it "ignores a blank amount param" do
    expect(amounts(amount_abs: "").length).to eq(6)
  end

  it "answers 400, never a 500, for anything that is not a non-negative decimal" do
    %w[lots -245 +245 1e3 245,00 $245 245. .5 NaN Infinity 0x10].each do |bad|
      %i[amount_abs amount_abs_min amount_abs_max].each do |key|
        get "/api/v1/cash_transactions", params: { key => bad }, headers: headers
        expect(response).to have_http_status(:bad_request), "#{key}=#{bad} answered #{response.status}"
        expect(response.parsed_body["error"]).to eq("#{key} must be a non-negative amount like 245.00")
      end
    end
  end

  it "answers 400 for an amount longer than the column could hold" do
    get "/api/v1/cash_transactions", params: { amount_abs: "9" * 40 }, headers: headers
    expect(response).to have_http_status(:bad_request)
  end

  it "stays inside the token's household" do
    other = create(:household)
    Current.set(household: other) { create(:cash_transaction, amount: -245.00, description: "THEIRS") }

    get "/api/v1/cash_transactions", params: { amount_abs: "245.00" }, headers: headers
    expect(response.parsed_body.map { |row| row["description"] }).not_to include("THEIRS")
  end
end
