require "rails_helper"

RSpec.describe Valuation::PortfolioPerformance do
  let(:security) { create(:security, ticker: "VTI", instrument_class: "etf") }

  def candle!(date, close)
    Candle.create!(security: security, date: date, close: close, adjusted_close: close,
                   currency: "USD", source: "alpha_vantage")
  end

  describe "account-group scope" do
    let(:purchase_type) { create(:transaction_type, :purchase) }
    let(:ira)           { create(:account, name: "Roth IRA") }
    let(:taxable)       { create(:account, name: "Brokerage") }

    def buy!(account, quantity, date)
      create(:investment_transaction, account: account, security: security, transaction_type: purchase_type,
                                      quantity: quantity, cost_usd: quantity * 100, amount_usd: quantity * 100,
                                      trade_date: date)
    end

    describe "scoped to a set of accounts" do
      before do
        candle!(Date.new(2026, 6, 1), 100)
        candle!(Date.new(2026, 6, 10), 110)
        buy!(ira, 10, Date.new(2026, 5, 1))
        # A deposit into the other account mid-window: a flow for the
        # household, none at all for the IRA alone.
        buy!(taxable, 50, Date.new(2026, 6, 5))
      end

      it "values only those accounts and counts only their ledger as flows" do
        result = described_class.call(from: Date.new(2026, 6, 1), to: Date.new(2026, 6, 10), account_ids: [ ira.id ])

        expect(result[:start_value]).to eq(1_000.0)
        expect(result[:end_value]).to eq(1_100.0)
        expect(result[:net_external_flows]).to eq(0.0)
        expect(result[:twr_pct]).to eq(10.0)
      end

      it "is the household's whole book without a scope" do
        result = described_class.call(from: Date.new(2026, 6, 1), to: Date.new(2026, 6, 10))

        expect(result[:end_value]).to eq(6_600.0)
        expect(result[:net_external_flows]).to eq(5_000.0)
      end
    end
  end

  describe "ledger flows" do
    let(:account) { create(:account) }
    let(:transfer_in) do
      create(:transaction_type, code: "ACATIN", category: TransactionType::Category::TRANSFER_IN)
    end

    before do
      (Date.new(2026, 6, 1)..Date.new(2026, 6, 10)).each { |d| candle!(d, 100) }
      create(:investment_transaction, account: account, security: security, transaction_type: create(:transaction_type, :purchase),
             quantity: 10, amount_usd: 1000, cost_usd: 1000, trade_date: Date.new(2026, 6, 1))
    end

    # Shares moved in kind arrive at market value. Entered at their old basis
    # (or at zero, as most CSV transfer rows carry no amount), the gap between
    # basis and value read as that day's return.
    [
      [ "carrying only the old cost basis", { amount_usd: nil, price_usd: nil, cost_usd: 400 } ],
      [ "carrying no amount at all",        { amount_usd: nil, price_usd: nil, cost_usd: nil } ]
    ].each do |desc, attrs|
      it "values a transfer-in #{desc} at the day's market value" do
        create(:investment_transaction, account: account, security: security, transaction_type: transfer_in,
               quantity: 10, trade_date: Date.new(2026, 6, 5), **attrs)

        result = described_class.call(from: Date.new(2026, 6, 2), to: Date.new(2026, 6, 10))

        expect(result[:net_external_flows]).to eq(1000.0)
        expect(result[:twr_pct]).to eq(0.0)
      end
    end

    # A coupon is paid out of the holding like a dividend; leaving it out of
    # the flows left it out of the return.
    it "counts a holding's interest as income leaving the pool, and cash interest not at all" do
      interest = create(:transaction_type, :interest)
      create(:investment_transaction, account: account, security: security, transaction_type: interest,
             quantity: nil, amount_usd: 50, income_usd: 50, trade_date: Date.new(2026, 6, 5))
      create(:investment_transaction, account: account, security: nil, transaction_type: interest,
             quantity: nil, amount_usd: 7, income_usd: 7, trade_date: Date.new(2026, 6, 6))

      result = described_class.call(from: Date.new(2026, 6, 2), to: Date.new(2026, 6, 10))

      expect(result[:net_external_flows]).to eq(-50.0)
      # Flow-at-start: 1000 / (1000 − 50) − 1. Without the flow the coupon
      # made no return at all.
      expect(result[:twr_pct]).to eq(5.26)
    end
  end
end
