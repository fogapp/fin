require "rails_helper"

RSpec.describe MarketData::PriceSeries do
  let(:security) { create(:security, ticker: "VTI") }

  describe ".daily_closes" do
    it "merges candles over legacy prices per date — one fresh candle never erases history" do
      MarketPrice.create!(security: security, date: Date.new(2026, 6, 1), close: 100)
      MarketPrice.create!(security: security, date: Date.new(2026, 6, 2), close: 101)
      Candle.create!(security: security, date: Date.new(2026, 6, 2), close: 200,
                     adjusted_close: 150, currency: "USD", source: "alpha_vantage")

      closes = described_class.daily_closes(security, from: Date.new(2026, 6, 1), to: Date.new(2026, 6, 3))

      expect(closes).to eq([
        [ Date.new(2026, 6, 1), BigDecimal("100") ], # legacy fills the gap
        [ Date.new(2026, 6, 2), BigDecimal("150") ]  # candle (adjusted) wins the date
      ])
    end

    it "returns empty when nothing is priced" do
      expect(described_class.daily_closes(security)).to eq([])
    end
  end

  describe ".edge_closes_by_security" do
    before do
      MarketPrice.create!(security: security, date: Date.new(2026, 1, 2), close: 90)
      MarketPrice.create!(security: security, date: Date.new(2026, 6, 3), close: 101)
      Candle.create!(security: security, date: Date.new(2026, 6, 3), close: 200,
                     adjusted_close: 150, currency: "USD", source: "alpha_vantage")
      Candle.create!(security: security, date: Date.new(2026, 1, 5), close: 95,
                     adjusted_close: 95, currency: "USD", source: "alpha_vantage")
    end

    it "returns the newest close, candles winning a shared date" do
      expect(described_class.edge_closes_by_security([ security.id ]))
        .to eq(security.id => [ Date.new(2026, 6, 3), BigDecimal("150") ])
    end

    it "returns the first close on or after a date across both tables" do
      expect(described_class.edge_closes_by_security([ security.id ], on_or_after: Date.new(2026, 1, 1)))
        .to eq(security.id => [ Date.new(2026, 1, 2), BigDecimal("90") ])
    end
  end

  describe ".close_on" do
    it "returns the close on the date, or the nearest earlier close within the window" do
      Candle.create!(security: security, date: Date.new(2026, 6, 5), close: 120,
                     currency: "USD", source: "coin_gecko")

      expect(described_class.close_on(security, Date.new(2026, 6, 5))).to eq(120)
      expect(described_class.close_on(security, Date.new(2026, 6, 8))).to eq(120)  # weekend gap
      expect(described_class.close_on(security, Date.new(2026, 6, 20))).to be_nil  # too stale
      expect(described_class.close_on(security, Date.new(2026, 6, 4))).to be_nil   # never looks forward
    end
  end

  describe ".latest_quote" do
    it "prefers the spot quote, then candles, then legacy" do
      MarketPrice.create!(security: security, date: 3.days.ago.to_date, close: 90)
      expect(described_class.latest_quote(security).price).to eq(90)

      Candle.create!(security: security, date: 2.days.ago.to_date, close: 95,
                     currency: "USD", source: "coin_gecko")
      expect(described_class.latest_quote(security).price).to eq(95)

      InstrumentQuote.create!(security: security, price: 99, currency: "USD",
                              source: "coin_market_cap", as_of: Time.current)
      quote = described_class.latest_quote(security)
      expect(quote.price).to eq(99)
      expect(quote.age_days).to eq(0)
    end

    it "falls back to the candle when the quote feed has gone stale behind it" do
      InstrumentQuote.create!(security: security, price: 99, currency: "USD",
                              source: "tiingo", as_of: 10.days.ago)
      Candle.create!(security: security, date: 1.day.ago.to_date, close: 120,
                     currency: "USD", source: "tiingo")

      quote = described_class.latest_quote(security)

      expect(quote.price).to eq(120)
      expect(quote.source).to eq("tiingo")
      expect(quote.age_days).to be <= 2
    end
  end

  describe ".edge_closes_by_security" do
    let(:other) { create(:security) }

    it "returns the newest close per instrument, candles winning a shared date" do
      MarketPrice.create!(security: security, date: Date.current - 5, close: 90)
      MarketPrice.create!(security: security, date: Date.current - 1, close: 91)
      Candle.create!(security: security, date: Date.current - 1, close: 95, adjusted_close: 94, currency: "USD", source: "tiingo")
      MarketPrice.create!(security: other, date: Date.current - 3, close: 10)

      closes = described_class.edge_closes_by_security([ security.id, other.id, create(:security).id ])

      expect(closes).to eq(security.id => [ Date.current - 1, 94.to_d ], other.id => [ Date.current - 3, 10.to_d ])
    end

    it "returns the first close on or after a date" do
      Candle.create!(security: security, date: Date.current - 40, close: 50, currency: "USD", source: "tiingo")
      Candle.create!(security: security, date: Date.current - 9, close: 60, currency: "USD", source: "tiingo")
      Candle.create!(security: security, date: Date.current - 2, close: 70, currency: "USD", source: "tiingo")

      closes = described_class.edge_closes_by_security([ security.id ], on_or_after: Date.current - 10)

      expect(closes[security.id]).to eq([ Date.current - 9, 60.to_d ])
    end
  end

  describe ".closes_before_by_security" do
    let(:other) { create(:security) }

    it "returns each instrument's newest close strictly before its own date" do
      MarketPrice.create!(security: security, date: Date.new(2026, 5, 1), close: 80)
      MarketPrice.create!(security: security, date: Date.new(2026, 5, 20), close: 90)
      MarketPrice.create!(security: security, date: Date.new(2026, 6, 1), close: 99)
      MarketPrice.create!(security: other, date: Date.new(2026, 4, 1), close: 10)
      MarketPrice.create!(security: other, date: Date.new(2026, 6, 15), close: 12)

      closes = described_class.closes_before_by_security(
        security.id => Date.new(2026, 6, 1), other.id => Date.new(2026, 6, 15), create(:security).id => Date.new(2026, 6, 1)
      )

      expect(closes).to eq(
        security.id => [ Date.new(2026, 5, 20), 90.to_d ], other.id => [ Date.new(2026, 4, 1), 10.to_d ]
      )
    end

    it "takes the newer of the two tables, candles winning a shared date" do
      MarketPrice.create!(security: security, date: Date.new(2026, 5, 20), close: 90)
      Candle.create!(security: security, date: Date.new(2026, 5, 20), close: 95, adjusted_close: 94, currency: "USD", source: "tiingo")
      Candle.create!(security: other, date: Date.new(2026, 5, 1), close: 20, currency: "USD", source: "tiingo")
      MarketPrice.create!(security: other, date: Date.new(2026, 5, 10), close: 21)

      closes = described_class.closes_before_by_security(
        security.id => Date.new(2026, 6, 1), other.id => Date.new(2026, 6, 1)
      )

      expect(closes).to eq(
        security.id => [ Date.new(2026, 5, 20), 94.to_d ], other.id => [ Date.new(2026, 5, 10), 21.to_d ]
      )
    end

    it "ignores intraday candles" do
      Candle.create!(security: security, date: Date.new(2026, 5, 20), close: 95, currency: "USD", source: "tiingo")
      Candle.create!(security: security, date: Date.new(2026, 5, 25), close: 97, currency: "USD", source: "tiingo",
                     granularity: "1h")

      closes = described_class.closes_before_by_security(security.id => Date.new(2026, 6, 1))

      expect(closes[security.id]).to eq([ Date.new(2026, 5, 20), 95.to_d ])
    end
  end

  describe ".latest_provider_candle_dates" do
    it "ignores custodian closes and instruments with no provider history" do
      custodian_only = create(:security)
      Candle.create!(security: security, date: Date.current - 4, close: 1, currency: "USD", source: "tiingo")
      Candle.create!(security: security, date: Date.current - 1, close: 1, currency: "USD",
                     source: MarketData::CustodianPrices::SOURCE)
      Candle.create!(security: custodian_only, date: Date.current - 1, close: 1, currency: "USD",
                     source: MarketData::CustodianPrices::SOURCE)

      expect(described_class.latest_provider_candle_dates([ security.id, custodian_only.id ]))
        .to eq(security.id => Date.current - 4)
    end
  end
end
