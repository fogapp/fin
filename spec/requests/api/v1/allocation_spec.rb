require "rails_helper"

RSpec.describe "Api::V1::Allocations", type: :request do
  let(:token)        { create(:api_token) }
  let(:auth_headers) { { "Authorization" => "Bearer #{token.raw_token}" } }
  let(:mix) { { targets: [ { asset_class: "Equity", target_pct: 70 }, { asset_class: "Fixed Income", target_pct: 30 } ] } }

  it "replaces the whole mix on each save and keeps the band unless sent" do
    put "/api/v1/allocation/targets", params: mix.merge(drift_band_pct: 4), headers: auth_headers, as: :json
    expect(response).to have_http_status(:ok)

    put "/api/v1/allocation/targets",
        params: { targets: [ { asset_class: "Equity", target_pct: 100 } ] }, headers: auth_headers, as: :json
    expect(response).to have_http_status(:ok)
    expect(AllocationTarget.sole.target_map).to eq("Equity" => 100.0)
    expect(response.parsed_body).to include("drift_band_pct" => 4.0)
  end

  it "rejects a negative new_cash" do
    get "/api/v1/allocation/plan", params: { new_cash: -5 }, headers: auth_headers
    expect(response).to have_http_status(:bad_request)
  end

  it "won't let a read-only token change the mix" do
    reader = create(:api_token, scope: ApiToken::Scope::Read)
    put "/api/v1/allocation/targets", params: mix,
                                      headers: { "Authorization" => "Bearer #{reader.raw_token}" }, as: :json
    expect(response).to have_http_status(:forbidden)
    expect(AllocationTarget.count).to eq(0)
  end

  it "keeps each household's mix to itself" do
    AllocationTarget.create!(targets: { "Equity" => 100 })

    other_household = create(:household)
    other_user      = create(:user)
    create(:household_membership, user: other_user, household: other_household)
    other_token   = create(:api_token, user: other_user, household: other_household)
    other_headers = { "Authorization" => "Bearer #{other_token.raw_token}" }

    get "/api/v1/allocation", headers: other_headers
    expect(response.parsed_body).to include("targets_set" => false)

    put "/api/v1/allocation/targets", params: mix, headers: other_headers, as: :json
    expect(response).to have_http_status(:ok)
    expect(AllocationTarget.unscoped.count).to eq(2)
    expect(AllocationTarget.unscoped.find_by(household_id: Current.household.id).target_map).to eq("Equity" => 100.0)
  end
end
