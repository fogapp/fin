require "rails_helper"

RSpec.describe MarketData::DailyStats do
  let(:security) { create(:security) }

  it "returns an empty hash for no ids" do
    expect(described_class.call([])).to eq({})
  end

  it "builds a sparkline and day change from recent closes" do
    create(:market_price, security: security, date: Date.current - 2, close: 100, adjusted_close: 100)
    create(:market_price, security: security, date: Date.current - 1, close: 105, adjusted_close: 105)

    stat = described_class.call([ security.id ])[security.id]
    expect(stat.spark).to eq([ 100.0, 105.0 ])
    expect(stat.day_change_pct).to eq(5.0)
    expect(stat.last_close).to eq(105.0)
    expect(stat.last_date).to eq(Date.current - 1)
  end

  it "prefers the spot quote's 24h change when present" do
    create(:market_price, security: security, date: Date.current - 2, close: 100, adjusted_close: 100)
    create(:market_price, security: security, date: Date.current - 1, close: 105, adjusted_close: 105)
    create(:instrument_quote, security: security, change_pct_24h: -3.25)

    stat = described_class.call([ security.id ])[security.id]
    expect(stat.day_change_pct).to eq(-3.25)
  end

  it "caps the sparkline at 30 points" do
    40.times do |i|
      create(:market_price, security: security, date: Date.current - i, close: 100 + i, adjusted_close: 100 + i)
    end

    stat = described_class.call([ security.id ])[security.id]
    expect(stat.spark.size).to eq(30)
    expect(stat.spark.last).to eq(100.0) # most recent close
  end

  it "leaves day change nil with a single close and no quote" do
    create(:market_price, security: security, date: Date.current - 1, close: 100, adjusted_close: 100)

    stat = described_class.call([ security.id ])[security.id]
    expect(stat.day_change_pct).to be_nil
  end

  describe "with a spot quote" do
    def close!(days_ago, close)
      Candle.create!(security: security, date: Date.current - days_ago, close: close, currency: "USD", source: "tiingo")
    end

    it "makes a fresh quote the latest price, the last sparkline point and the change from the prior close" do
      close!(2, 100)
      close!(1, 110)
      InstrumentQuote.create!(security: security, price: 121, currency: "USD", source: "tiingo", as_of: Time.current)

      stat = described_class.call([ security.id ])[security.id]

      expect(stat.last_close).to eq(121.0)
      expect(stat.last_date).to eq(Date.current)
      expect(stat.source).to eq("tiingo")
      expect(stat.spark.last(3)).to eq([ 100.0, 110.0, 121.0 ])
      expect(stat.day_change_pct).to eq(10.0)
    end

    it "ignores a quote that is older than the newest close" do
      close!(1, 110)
      close!(0, 115)
      InstrumentQuote.create!(security: security, price: 50, currency: "USD", source: "tiingo",
                              as_of: 6.days.ago, change_pct_24h: 42)

      stat = described_class.call([ security.id ])[security.id]

      expect(stat.last_close).to eq(115.0)
      expect(stat.source).to eq("eod")
      expect(stat.day_change_pct).to eq(4.55)
    end

    it "covers an instrument that has a quote but no closes yet" do
      InstrumentQuote.create!(security: security, price: 7, currency: "USD", source: "coin_market_cap", as_of: Time.current)

      stat = described_class.call([ security.id ])[security.id]

      expect(stat).to have_attributes(last_close: 7.0, spark: [ 7.0 ], day_change_pct: nil)
    end
  end

  it "reports no day change for a price that is no longer current" do
    Candle.create!(security: security, date: Date.current - 16, close: 100, currency: "USD", source: "tiingo")
    Candle.create!(security: security, date: Date.current - 15, close: 150, currency: "USD", source: "tiingo")

    stat = described_class.call([ security.id ])[security.id]

    expect(stat.last_close).to eq(150.0)
    expect(stat.day_change_pct).to be_nil
  end
end
