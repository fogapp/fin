require "rails_helper"

RSpec.describe MarketData::QuoteSync do
  def ny(*args) = Time.find_zone("America/New_York").local(*args)

  let(:market_hours) { ny(2026, 11, 19, 11, 0) }
  let(:aapl) { create(:security, ticker: "AAPL", instrument_class: "equity", watched: true) }
  let(:fund) { create(:security, ticker: "VTSAX", instrument_class: "mutual_fund", watched: true) }

  before do
    allow(Tiingo).to receive(:configured?).and_return(true)
    allow(Tiingo).to receive(:api_key).and_return("test-key")
  end

  def stub_iex(rows)
    stub_request(:get, %r{api\.tiingo\.com/iex/}).to_return(status: 200, body: rows.to_json)
  end

  describe "equities" do
    it "writes one quote per exchange-traded instrument from a single request" do
      aapl
      fund
      spy = create(:security, ticker: "SPY", instrument_class: "etf")
      stub = stub_iex([
        { "ticker" => "SPY", "tngoLast" => 660.0, "prevClose" => 650.0, "timestamp" => "2026-11-19T16:00:00+00:00" },
        { "ticker" => "AAPL", "tngoLast" => 271.5, "prevClose" => 268.0, "timestamp" => "2026-11-19T16:00:00+00:00" }
      ])

      result = travel_to(market_hours) { described_class.run(now: market_hours, crypto: false) }

      expect(result.equities).to eq(2)
      expect(stub).to have_been_requested.once
      expect(WebMock).to have_requested(:get, %r{iex/}).with(query: { "tickers" => "spy,aapl" }) # no mutual fund
      quote = InstrumentQuote.find_by(security_id: aapl.id)
      expect(quote).to have_attributes(price: 271.5, source: "tiingo", as_of: Time.utc(2026, 11, 19, 16, 0))
      expect(quote.change_pct_24h).to be_within(0.001).of(1.306)
      expect(InstrumentQuote.find_by(security_id: spy.id).price).to eq(660)
      expect(InstrumentQuote.where(security_id: fund.id)).to be_empty
    end

    it "does not poll outside market hours" do
      aapl
      stub = stub_iex([])

      described_class.run(now: ny(2026, 11, 21, 11, 0), crypto: false)
      described_class.run(now: ny(2026, 11, 19, 22, 0), crypto: false)

      expect(stub).not_to have_been_requested
    end

    it "pauses for a day when the feed answers with far more than it was asked for" do
      aapl
      original_cache = Rails.cache
      Rails.cache = ActiveSupport::Cache::MemoryStore.new
      flood = Array.new(50) { |i| { "ticker" => "T#{i}", "tngoLast" => 1.0, "prevClose" => 1.0 } }
      stub = stub_iex(flood)

      2.times { described_class.run(now: market_hours, crypto: false) }

      expect(stub).to have_been_requested.once
      expect(InstrumentQuote.count).to eq(0)
    ensure
      Rails.cache = original_cache if original_cache
    end

    it "is skipped, without a request, when Tiingo isn't configured" do
      allow(Tiingo).to receive(:configured?).and_return(false)
      aapl

      expect(described_class.run(now: market_hours).skipped).to eq("tiingo not configured")
    end
  end

  describe "crypto" do
    let(:btc)  { create(:security, ticker: "BTC", instrument_class: "crypto", watched: true) }
    let(:junk) { create(:security, ticker: "MINKY", instrument_class: "crypto", watched: true) }

    def pin!(security)
      Candle.create!(security: security, date: Date.current - 2, close: 1, currency: "USD", source: "tiingo")
      InstrumentDataLink.create!(security: security, capability: MarketData::Capability::Candles,
                                 provider: MarketData::Provider::Tiingo)
    end

    it "tops up candles and writes a spot quote for every pinned token in one request" do
      pin!(btc)
      pin!(junk)
      body = [ { "ticker" => "btcusd", "priceData" => [
        { "date" => "#{(Date.current - 1).iso8601}T00:00:00+00:00", "open" => 88_000, "high" => 91_000, "low" => 87_000, "close" => 90_000, "volume" => 5 },
        { "date" => "#{Date.current.iso8601}T00:00:00+00:00", "open" => 90_000, "high" => 93_000, "low" => 89_500, "close" => 92_700, "volume" => 2 }
      ] } ]
      stub = stub_request(:get, %r{api\.tiingo\.com/tiingo/crypto/prices})
        .with(query: hash_including("tickers" => "btcusd,minkyusd")).to_return(status: 200, body: body.to_json)

      result = described_class.run(now: ny(2026, 11, 21, 3, 0)) # a Saturday night: crypto doesn't close

      expect(result).to have_attributes(equities: 0, crypto: 1)
      expect(stub).to have_been_requested.once
      expect(Candle.find_by(security_id: btc.id, date: Date.current).close).to eq(92_700)
      quote = InstrumentQuote.find_by(security_id: btc.id)
      expect(quote.price).to eq(92_700)
      expect(quote.change_pct_24h).to eq(3)
      expect(btc.reload.last_synced_at).to be_present
      # The token Tiingo left out is one it doesn't price: recorded, not retried as a success.
      expect(InstrumentDataLink.find_by(security_id: junk.id).consecutive_failures).to eq(1)
    end

    it "leaves tokens with no history to the candle sync's first backfill" do
      InstrumentDataLink.create!(security: btc, capability: MarketData::Capability::Candles,
                                 provider: MarketData::Provider::Tiingo)
      stub = stub_request(:get, %r{api\.tiingo\.com/tiingo/crypto/prices})

      described_class.run(now: ny(2026, 11, 21, 3, 0))

      expect(stub).not_to have_been_requested
    end
  end
end
