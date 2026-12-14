require "rails_helper"

RSpec.describe Valuation::HoldingHistory do
  let(:security) { create(:security, ticker: "VTI", instrument_class: "etf") }
  let(:account)  { create(:account, name: "Brokerage") }
  let(:to)       { Date.new(2026, 6, 30) }

  let(:purchase_type) { create(:transaction_type, :purchase) }
  let(:sale_type)     { create(:transaction_type, :sale) }
  let(:dividend_type) { create(:transaction_type, :dividend) }

  def candles!(sec, prices)
    prices.each do |date, close|
      Candle.create!(security: sec, date: date, close: close, adjusted_close: close, currency: "USD", source: "alpha_vantage")
    end
  end

  def trade!(type, quantity, amount, date, sec: security, acct: account)
    create(:investment_transaction, account: acct, security: sec, transaction_type: type, quantity: quantity,
                                    amount_usd: amount, cost_usd: type == purchase_type ? amount : nil,
                                    price_usd: nil, trade_date: date)
  end

  def dividend!(amount, date)
    create(:investment_transaction, account: account, security: security, transaction_type: dividend_type,
                                    quantity: nil, amount_usd: amount, income_usd: amount, price_usd: nil, trade_date: date)
  end

  subject(:history) { described_class.new(security, to: to).call }

  # $100 → $120 over June. Buy 10 on the 2nd, 5 more on the 10th, sell 5 on
  # the 20th; a $20 dividend on the 15th.
  context "with buys, a sale and a dividend" do
    before do
      candles!(security, (Date.new(2026, 6, 1)..to).to_h { |d| [ d, d < Date.new(2026, 6, 10) ? 100 : (d < Date.new(2026, 6, 20) ? 110 : 120) ] })
      trade!(purchase_type, 10, 1_000, Date.new(2026, 6, 2))
      trade!(purchase_type, 5, 550, Date.new(2026, 6, 10))
      dividend!(20, Date.new(2026, 6, 15))
      trade!(sale_type, -5, 600, Date.new(2026, 6, 20))
    end

    it "splits the holding's value into what went in and what it earned" do
      summary = history[:summary]

      expect(summary).to include(
        value: 1_200.0,              # 10 × $120
        purchases: 1_550.0,
        sales: 600.0,
        carried_in: 0.0,
        net_contributions: 950.0,    # 1,550 − 600
        change_in_value: 250.0,      # 1,200 − 950
        income: 20.0,
        total_return: 270.0
      )
    end

    it "starts the day before the first trade, at nothing" do
      expect(history[:from]).to eq("2026-06-01")
      expect(history[:series].first).to eq(date: "2026-06-01", value: 0.0, net_contributions: 0.0, income: 0.0)
    end

    it "carries running totals through to the last day" do
      by_date = history[:series].index_by { |p| p[:date] }

      expect(by_date["2026-06-02"]).to include(value: 1_000.0, net_contributions: 1_000.0)
      expect(by_date["2026-06-15"]).to include(value: 1_650.0, net_contributions: 1_550.0, income: 20.0)
      expect(history[:series].last).to eq(date: "2026-06-30", value: 1_200.0, net_contributions: 950.0, income: 20.0)
    end

    it "groups income by year and totals per account" do
      expect(history[:income_by_year]).to eq([ { year: 2026, amount: 20.0 } ])
      expect(history[:by_account]).to eq([
        { account_id: account.id, account_name: "Brokerage", value: 1_200.0, net_contributions: 950.0,
          change_in_value: 250.0, income: 20.0 }
      ])
    end

    it "lists each day income was paid" do
      dividend!(5, Date.new(2026, 6, 25))

      expect(history[:priced]).to be(true)
      expect(history[:income_events]).to eq([ { date: "2026-06-15", amount: 20.0 }, { date: "2026-06-25", amount: 5.0 } ])
    end

    it "computes a time-weighted return net of the money moved" do
      # Flow-at-start: the 10th 1,650 / (1,000 + 550), the dividend's 15th
      # 1,650 / (1,650 − 20), the sale's 20th 1,200 / (1,650 − 600).
      expect(history[:summary][:twr_pct]).to eq(((1650.0 / 1550) * (1650.0 / 1630) * (1200.0 / 1050) - 1).*(100).round(2))
    end

    it "leaves out other instruments in the same account" do
      other = create(:security, ticker: "BND")
      candles!(other, { Date.new(2026, 6, 1) => 50 })
      trade!(purchase_type, 100, 5_000, Date.new(2026, 6, 5), sec: other)

      expect(history[:summary][:value]).to eq(1_200.0)
      expect(history[:summary][:net_contributions]).to eq(950.0)
    end
  end

  context "with shares the ledger never saw arrive" do
    before do
      candles!(security, (Date.new(2026, 6, 1)..to).to_h { |d| [ d, d < Date.new(2026, 6, 15) ? 100 : 130 ] })
      trade!(purchase_type, 10, 1_000, Date.new(2026, 6, 10))
      # The custodian reports 30: 20 were already there.
      create(:position_snapshot, account: account, security: security, as_of_date: to, quantity: 30,
                                 price: 130, market_value: 3_900)
    end

    it "counts them as carried in at their value on the first day" do
      expect(history[:summary]).to include(
        carried_in: 2_000.0, purchases: 1_000.0, net_contributions: 3_000.0,
        value: 3_900.0, change_in_value: 900.0
      )
    end
  end

  context "with shares that converted into it" do
    let(:old) { create(:security, ticker: "OLDCO") }

    before do
      candles!(old, (Date.new(2026, 6, 1)..to).to_h { |d| [ d, 50 ] })
      candles!(security, (Date.new(2026, 6, 1)..to).to_h { |d| [ d, d < Date.new(2026, 6, 20) ? 100 : 110 ] })
      trade!(purchase_type, 20, 1_000, Date.new(2026, 6, 2), sec: old)
      SecurityConversion.create!(from_security: old, to_security: security, effective_date: Date.new(2026, 6, 15),
                                 ratio: 0.5, status: SecurityConversion::Status::Confirmed)
    end

    it "counts the arrival as money in, not as gain" do
      summary = history[:summary]

      expect(history[:from]).to eq("2026-06-14")
      expect(summary[:other_flows]).to eq(1_000.0) # 10 shares × $100 on arrival
      expect(summary[:value]).to eq(1_100.0)
      expect(summary[:change_in_value]).to eq(100.0)
    end

    it "shows the old instrument's shares leaving" do
      summary = described_class.new(old, to: to).call[:summary]

      expect(summary[:other_flows]).to eq(-1_000.0)
      expect(summary[:value]).to eq(0.0)
      expect(summary[:change_in_value]).to eq(0.0)
    end
  end

  context "with a private fund nothing prices" do
    let(:security) { create(:security, ticker: nil, name: "Private Fund LP", instrument_class: "other") }

    before { trade!(purchase_type, 10, 1_000, Date.new(2026, 1, 5)) }

    def snapshot!(price:, market_value:)
      create(:position_snapshot, account: account, security: security, as_of_date: to, quantity: 10,
                                 price: price, market_value: market_value)
    end

    it "says so, instead of reporting the money put in as lost" do
      snapshot!(price: 0, market_value: 0)
      dividend!(40, Date.new(2026, 3, 31))

      expect(history[:priced]).to be(false)
      expect(history[:summary]).to include(net_contributions: 1_000.0, income: 40.0, twr_pct: nil,
                                           twr_annualized_pct: nil, xirr_pct: nil)
      expect(history[:series].last).to include(net_contributions: 1_000.0, income: 40.0)
    end

    it "is priced once the custodian reports a price" do
      snapshot!(price: 110, market_value: 1_100)

      expect(history[:priced]).to be(true)
      expect(history[:summary]).to include(value: 1_100.0, change_in_value: 100.0)
    end

    it "counts the gain once it's sold, priced or not" do
      trade!(sale_type, -10, 1_300, Date.new(2026, 5, 1))

      expect(history[:priced]).to be(true)
      expect(history[:summary]).to include(value: 0.0, net_contributions: -300.0, change_in_value: 300.0)
    end
  end

  it "is empty for an instrument the household never held" do
    expect(history).to include(from: nil, summary: nil, series: [], by_account: [])
  end
end
