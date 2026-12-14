require "rails_helper"

RSpec.describe Tiingo::Client do
  subject(:client) { described_class.new(api_key: "test-key") }

  around do |example|
    MarketData::Quota.store = ActiveSupport::Cache::MemoryStore.new
    example.run
  ensure
    MarketData::Quota.store = nil
  end

  describe "symbols" do
    it "writes share classes the way Tiingo does and reads them back" do
      expect(described_class.symbol("BRK.B")).to eq("brk-b")
      expect(described_class.symbol("BRK/B")).to eq("brk-b")
      expect(described_class.ticker("brk-b")).to eq("BRK.B")
    end

    it "asks for BRK-B, which is the ticker Tiingo answered 404 for when sent with a dot" do
      stub = stub_request(:get, "https://api.tiingo.com/tiingo/daily/brk-b/prices").to_return(status: 200, body: "[]")

      client.daily_prices("BRK.B")

      expect(stub).to have_been_requested
    end
  end

  it "raises NotFoundError for a symbol Tiingo doesn't carry" do
    stub_request(:get, %r{tiingo/daily/nope/prices})
      .to_return(status: 404, body: { detail: "Error: Ticker 'NOPE' not found" }.to_json)

    expect { client.daily_prices("NOPE") }.to raise_error(Tiingo::NotFoundError, /not found/)
  end

  describe "the shared allowance" do
    it "counts every request" do
      stub_request(:get, %r{tiingo/daily/aapl/prices}).to_return(status: 200, body: "[]")

      2.times { client.daily_prices("AAPL") }

      expect(MarketData::Quota.used(MarketData::Provider::Tiingo, :hour)).to eq(2)
    end

    it "stops calling after a 429 instead of collecting more of them" do
      stub = stub_request(:get, %r{tiingo/daily/aapl/prices}).to_return(status: 429, body: "")

      expect { client.daily_prices("AAPL") }.to raise_error(Tiingo::RateLimitError)
      expect { client.daily_prices("AAPL") }.to raise_error(Tiingo::RateLimitError, /rate limited until/)

      expect(stub).to have_been_requested.once
    end
  end

  describe "#crypto_prices_batch" do
    it "asks for many pairs in one request and keys the answer by pair" do
      body = [
        { "ticker" => "btcusd", "priceData" => [ { "date" => "2026-11-19T00:00:00+00:00", "close" => 90_000.0, "volume" => 1 } ] },
        { "ticker" => "ethusd", "priceData" => [ { "date" => "2026-11-19T00:00:00+00:00", "close" => 3_000.0, "volume" => 1 } ] }
      ]
      stub = stub_request(:get, %r{api\.tiingo\.com/tiingo/crypto/prices})
        .with(query: hash_including("tickers" => "btcusd,ethusd,minkyusd", "resampleFreq" => "1day"))
        .to_return(status: 200, body: body.to_json)

      prices = client.crypto_prices_batch(%w[btcusd ethusd minkyusd], start_date: Date.new(2026, 11, 12))

      expect(stub).to have_been_requested.once
      expect(prices.keys).to eq(%w[btcusd ethusd]) # the pair Tiingo doesn't carry is simply absent
      expect(prices["ethusd"].sole).to include(date: Date.new(2026, 11, 19), close: 3_000)
    end
  end

  describe "#iex_quotes" do
    it "asks for many tickers in one request and reads last price and previous close" do
      body = [
        { "ticker" => "AAPL", "tngoLast" => 271.5, "prevClose" => 268.0, "timestamp" => "2026-11-20T15:04:00+00:00" },
        { "ticker" => "BRK-B", "tngoLast" => 510.0, "prevClose" => 505.0, "timestamp" => "2026-11-20T15:04:01+00:00" },
        { "ticker" => "HALT", "tngoLast" => nil, "prevClose" => 9.0 }
      ]
      stub = stub_request(:get, "https://api.tiingo.com/iex/")
        .with(query: { "tickers" => "aapl,brk-b,halt" }).to_return(status: 200, body: body.to_json)

      quotes = client.iex_quotes(%w[AAPL BRK.B HALT])

      expect(stub).to have_been_requested.once
      expect(quotes.map { |q| q[:ticker] }).to eq(%w[AAPL BRK.B])
      expect(quotes.first).to include(price: 271.5, prev_close: 268, as_of: Time.utc(2026, 11, 20, 15, 4))
    end
  end

  describe "#symbol_search" do
    it "returns ticker, name, type and whether the listing is active" do
      body = [
        { "ticker" => "nvda", "name" => "NVIDIA Corp", "assetType" => "Stock", "isActive" => true },
        { "ticker" => "nvdq", "name" => "Old Thing", "assetType" => "ETF", "isActive" => false }
      ]
      stub_request(:get, "https://api.tiingo.com/tiingo/utilities/search")
        .with(query: { "query" => "nvd" }).to_return(status: 200, body: body.to_json)

      expect(client.symbol_search("nvd")).to eq([
        { ticker: "NVDA", name: "NVIDIA Corp", security_type: "Stock", active: true },
        { ticker: "NVDQ", name: "Old Thing", security_type: "ETF", active: false }
      ])
    end
  end
end
