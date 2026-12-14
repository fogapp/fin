require "rails_helper"

RSpec.describe Api::ResponseCacheWarmer, type: :request do
  let(:token)        { create(:api_token) }
  let(:auth_headers) { { "Authorization" => "Bearer #{token.raw_token}" } }
  let(:household)    { token.household }

  around do |example|
    original = Rails.cache
    Rails.cache = ActiveSupport::Cache::MemoryStore.new
    example.run
  ensure
    Rails.cache = original
  end

  # As the job runs it: for one household, in the instance time zone.
  def warm
    Current.set(household: household) do
      Time.use_zone(InstanceSetting.time_zone) { described_class.call }
    end
  end

  before do
    create(:account, household: household, account_type: "Checking", balance: 1000, balance_usd: 1000)
  end

  let(:filled) do
    %w[dashboard_portfolio_chart net_worth dashboard portfolio portfolio_performance portfolio_performance]
  end

  # The point of the warmer: these are the requests the dashboard and
  # Portfolio pages open with, and each must find the entry the warmer
  # wrote. A key that drifted from its endpoint's would leave the request
  # computing after all.
  it "fills the entries the pages' requests read" do
    expect(warm).to eq(filled)

    expect(Api::Render::Dashboard).not_to receive(:new)
    expect(Api::Render::Portfolio).not_to receive(:new)
    expect(NetWorthHistory).not_to receive(:new)
    expect(Valuation::PortfolioPerformance).not_to receive(:call)
    today = Time.use_zone(InstanceSetting.time_zone) { Date.current }

    get "/api/v1/portfolio", headers: auth_headers
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body).to have_key("portfolio_history")

    # The Portfolio page's default "1Y", and the dashboard widget's year to date.
    [ today - 1.year, today.beginning_of_year ].each do |from|
      get "/api/v1/portfolio/performance?from=#{from.iso8601}", headers: auth_headers
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to have_key("twr_pct")
    end

    get "/api/v1/dashboard", headers: auth_headers
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body).to have_key("stats")

    get "/api/v1/dashboard/portfolio_chart", headers: auth_headers
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body).to have_key("series")

    get "/api/v1/net_worth?range=1y", headers: auth_headers
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.dig("stats", "net_worth")).to eq(1000.0)
  end

  it "computes nothing while the entries are there" do
    warm

    expect(Api::Render::Dashboard).not_to receive(:new)
    expect(NetWorthHistory).not_to receive(:new)
    expect(Valuation::PortfolioPerformance).not_to receive(:call)
    expect(warm).to eq([])
  end

  it "fills them again after a household write rotates the key" do
    warm
    Current.set(household: household) { create(:cash_transaction, household: household) }

    expect(warm).to eq(filled)
  end

  it "values the trailing year once for everything that reads it" do
    # The chart, net worth, the portfolio history and the 1Y performance
    # share one run; the year-to-date performance is the other.
    expect(Valuation::PortfolioSeries).to receive(:call_by_account_with_flows).twice.and_call_original

    warm
  end
end
