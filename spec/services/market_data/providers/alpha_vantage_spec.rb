require "rails_helper"

RSpec.describe MarketData::Providers::AlphaVantage do
  let(:security) { create(:security, ticker: "AAPL", instrument_class: "equity") }
  let(:link) do
    InstrumentDataLink.create!(security: security, capability: MarketData::Capability::Candles,
                               provider: MarketData::Provider::AlphaVantage)
  end

  before { allow(AlphaVantage).to receive(:api_key).and_return("test-key") }

  def stub_function(function, body)
    stub_request(:get, "https://www.alphavantage.co/query")
      .with(query: hash_including("function" => function)).to_return(status: 200, body: body.to_json)
  end

  it "falls back to raw daily closes when the adjusted series is a paid endpoint for this key" do
    stub_function("TIME_SERIES_DAILY_ADJUSTED", { "Information" => "This is a premium endpoint." })
    raw = stub_function("TIME_SERIES_DAILY", { "Time Series (Daily)" => {
      "2026-11-19" => { "1. open" => "268.0", "2. high" => "272.0", "3. low" => "267.0", "4. close" => "271.5", "5. volume" => "1000" }
    } })

    expect(described_class.new.sync_candles(security, link)).to eq(1)

    expect(raw).to have_been_requested.once
    candle = Candle.find_by(security_id: security.id, date: Date.new(2026, 11, 19))
    expect(candle).to have_attributes(close: 271.5, adjusted_close: 271.5, source: "alpha_vantage")
  end

  it "asks for the full series when the stored history has a gap wider than the compact window" do
    full = stub_request(:get, "https://www.alphavantage.co/query")
      .with(query: hash_including("function" => "TIME_SERIES_DAILY_ADJUSTED", "outputsize" => "full"))
      .to_return(status: 200, body: { "Time Series (Daily)" => {} }.to_json)

    described_class.new.sync_candles(security, link, since: Date.current - 400)

    expect(full).to have_been_requested.once
  end
end
