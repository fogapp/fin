require "rails_helper"

RSpec.describe Instruments::TickerSearch do
  subject(:search) { described_class.new }

  let(:alpha_vantage) { instance_double(AlphaVantage::Client, symbol_search: []) }
  let(:tiingo)        { instance_double(Tiingo::Client, symbol_search: []) }
  let(:coin_gecko)    { instance_double(CoinGecko::Client, search_coins: []) }

  def match(ticker:, name: ticker, type: "Equity")
    { ticker: ticker, name: name, security_type: type, region: "United States",
      currency: "USD", match_score: 1.0 }
  end

  def tickers(query)
    search.call(query).results.map { |r| r[:ticker] }
  end

  before do
    allow(AlphaVantage).to receive(:configured?).and_return(true)
    allow(Tiingo).to receive(:configured?).and_return(false)
    allow(AlphaVantage::Client).to receive(:new).and_return(alpha_vantage)
    allow(Tiingo::Client).to receive(:new).and_return(tiingo)
    allow(CoinGecko::Client).to receive(:new).and_return(coin_gecko)
  end

  it "returns provider matches with a mapped instrument class" do
    allow(alpha_vantage).to receive(:symbol_search).with("NV").and_return([
      match(ticker: "NVDA", name: "NVIDIA Corporation"),
      match(ticker: "NVQ", name: "Some ETF", type: "ETF")
    ])

    found = search.call("NV")
    expect(found.status).to eq("ok")
    expect(found.results.map { |r| r[:ticker] }).to eq(%w[NVDA NVQ])
    expect(found.results.first[:instrument_class]).to eq(Instruments::InstrumentClass::Equity)
    expect(found.results.last[:instrument_class]).to eq(Instruments::InstrumentClass::Etf)
  end

  it "leaves out tickers the household already tracks — the page's local filter shows those" do
    SecurityWatch.create!(security: create(:security, ticker: "NVDA"), household: Current.household)
    allow(alpha_vantage).to receive(:symbol_search).and_return([ match(ticker: "NVDA"), match(ticker: "NVDL") ])

    expect(tickers("NVD")).to eq([ "NVDL" ])
  end

  it "keeps a ticker that exists globally but that this household doesn't track" do
    create(:security, ticker: "NVDA") # another household's instrument: visible nowhere on this one's page
    allow(alpha_vantage).to receive(:symbol_search).and_return([ match(ticker: "NVDA") ])

    expect(tickers("NVDA")).to eq([ "NVDA" ])
  end

  it "ranks the exact symbol first, then US listings, over provider order" do
    allow(alpha_vantage).to receive(:symbol_search).and_return([
      match(ticker: "NVD.DEX", name: "NVIDIA (XETRA)").merge(region: "XETRA", match_score: 0.95),
      match(ticker: "NVDL", name: "GraniteShares 2x Long NVDA", type: "ETF").merge(match_score: 0.6),
      match(ticker: "NVDA34.SAO", name: "NVIDIA BDR").merge(region: "Brazil/Sao Paolo", match_score: 0.7),
      match(ticker: "NVDA", name: "NVIDIA Corporation").merge(match_score: 0.9)
    ])

    # Exact match first; NVDL is the only other US listing; foreign listings
    # trail in match-score order.
    expect(tickers("nvda")).to eq(%w[NVDA NVDL NVD.DEX NVDA34.SAO])
  end

  it "drops untrackable types (currencies, indices)" do
    allow(alpha_vantage).to receive(:symbol_search).and_return([
      match(ticker: "USDEUR", type: "Currency"),
      match(ticker: "NVDA")
    ])

    expect(tickers("NV")).to eq([ "NVDA" ])
  end

  it "searches single-letter tickers (F, T, V) and skips only blank queries" do
    allow(alpha_vantage).to receive(:symbol_search).with("F").and_return([ match(ticker: "F", name: "Ford Motor") ])

    expect(tickers("F")).to eq([ "F" ])
    expect(search.call("  ").results).to eq([])
  end

  describe "provider choice" do
    it "asks Tiingo first when it is configured, mapping its asset types and share-class symbols" do
      allow(Tiingo).to receive(:configured?).and_return(true)
      allow(tiingo).to receive(:symbol_search).with("BRK").and_return([
        { ticker: "BRK.B", name: "Berkshire Hathaway Inc", security_type: "Stock", active: true },
        { ticker: "BRKOLD", name: "Delisted thing", security_type: "Stock", active: false },
        { ticker: "BRKX", name: "Some Fund", security_type: "Mutual Fund", active: true }
      ])

      found = search.call("BRK")

      expect(found.results.map { |r| [ r[:ticker], r[:instrument_class] ] }).to eq([
        [ "BRK.B", Instruments::InstrumentClass::Equity ],
        [ "BRKX", Instruments::InstrumentClass::MutualFund ]
      ])
      expect(alpha_vantage).not_to have_received(:symbol_search)
    end

    it "falls back to Alpha Vantage when Tiingo is out of allowance" do
      allow(Tiingo).to receive(:configured?).and_return(true)
      allow(tiingo).to receive(:symbol_search).and_raise(Tiingo::RateLimitError, "hourly allocation")
      allow(alpha_vantage).to receive(:symbol_search).and_return([ match(ticker: "NVDA") ])

      found = search.call("NVDA")

      expect(found.status).to eq("ok")
      expect(found.results.map { |r| r[:ticker] }).to eq([ "NVDA" ])
    end
  end

  describe "status" do
    it "is unconfigured when no equity search provider has a key" do
      allow(AlphaVantage).to receive(:configured?).and_return(false)

      found = search.call("NVDA")

      expect(found.status).to eq("unconfigured")
      expect(found.results).to eq([])
      expect(alpha_vantage).not_to have_received(:symbol_search)
    end

    it "is rate_limited when every provider refuses" do
      allow(alpha_vantage).to receive(:symbol_search).and_raise(AlphaVantage::RateLimitError, "throttled")

      expect(search.call("NVDA")).to have_attributes(status: "rate_limited", results: [])
    end

    it "is error when the provider fails" do
      allow(alpha_vantage).to receive(:symbol_search).and_raise(AlphaVantage::Error, "boom")

      expect(search.call("NVDA")).to have_attributes(status: "error", results: [])
    end
  end

  describe "crypto" do
    it "adds the best-ranked coin per symbol from CoinGecko, after an exact equity match" do
      allow(alpha_vantage).to receive(:symbol_search).and_return([ match(ticker: "SOL", name: "Emeren Group") ])
      allow(coin_gecko).to receive(:search_coins).with("sol").and_return([
        { id: "solana", symbol: "SOL", name: "Solana", rank: 5 },
        { id: "sol-wormhole", symbol: "SOL", name: "SOL (Wormhole)", rank: 900 },
        { id: "unranked", symbol: "SOLX", name: "Unranked", rank: nil }
      ])

      found = search.call("sol")

      expect(found.results.map { |r| [ r[:ticker], r[:name], r[:instrument_class] ] }).to eq([
        [ "SOL", "Emeren Group", Instruments::InstrumentClass::Equity ],
        [ "SOL", "Solana", Instruments::InstrumentClass::Crypto ]
      ])
    end

    it "still answers when CoinGecko refuses" do
      allow(alpha_vantage).to receive(:symbol_search).and_return([ match(ticker: "NVDA") ])
      allow(coin_gecko).to receive(:search_coins).and_raise(CoinGecko::Client::RateLimitError, "429")

      expect(search.call("NVDA")).to have_attributes(status: "ok")
      expect(tickers("NVDA")).to eq([ "NVDA" ])
    end
  end

  describe "#lookup" do
    it "returns the exact-ticker match" do
      allow(alpha_vantage).to receive(:symbol_search).with("NVDA").and_return([ match(ticker: "NVDL"), match(ticker: "NVDA") ])

      found = search.lookup("nvda")

      expect(found.status).to eq("ok")
      expect(found.match).to include(ticker: "NVDA", instrument_class: Instruments::InstrumentClass::Equity)
    end

    it "answers ok with no match when the provider knows no such ticker" do
      expect(search.lookup("NVDAA")).to have_attributes(status: "ok", match: nil)
    end

    it "reports that it couldn't check, without asking CoinGecko" do
      allow(AlphaVantage).to receive(:configured?).and_return(false)

      expect(search.lookup("NVDA")).to have_attributes(status: "unconfigured", match: nil)
      expect(coin_gecko).not_to have_received(:search_coins)
    end
  end
end
