require "rails_helper"

RSpec.describe Valuation::SharedPortfolioSeries do
  let(:from)     { Date.new(2026, 6, 1) }
  let(:to)       { Date.new(2026, 6, 5) }
  let(:security) { create(:security, ticker: "VTI", instrument_class: "etf") }
  let(:bond)     { create(:security, ticker: "BND", instrument_class: "etf") }
  let(:purchase) { create(:transaction_type, :purchase) }
  let(:reported) { create(:account) }
  let(:ledger)   { create(:account) }

  before do
    # One account the custodian reports on (ledger short of the snapshot, so
    # it is anchored), one that only has a ledger.
    create(:investment_transaction, account: reported, security: security, transaction_type: purchase,
           quantity: 4, cost_usd: 400, trade_date: Date.new(2026, 6, 2))
    create(:position_snapshot, account: reported, security: security, as_of_date: to,
           quantity: 10, price: 100, market_value: 1000)
    create(:investment_transaction, account: ledger, security: bond, transaction_type: purchase,
           quantity: 5, cost_usd: 250, trade_date: Date.new(2026, 6, 3))
    [ [ security, 100 ], [ bond, 50 ] ].each do |sec, close|
      Candle.create!(security: sec, date: from, close: close, adjusted_close: close, currency: "USD", source: "tiingo")
    end
  end

  it "gives each account the series a run narrowed to it gives" do
    [ [ reported.id ], [ ledger.id ], [ reported.id, ledger.id ] ].each do |ids|
      expect(described_class.by_account(from: from, to: to, account_ids: ids))
        .to eq(Valuation::PortfolioSeries.call_by_account(from: from, to: to, account_ids: ids))
    end
    expect(described_class.by_account(from: from, to: to))
      .to eq(Valuation::PortfolioSeries.call_by_account(from: from, to: to))
  end

  it "totals to the series PortfolioSeries.call returns" do
    expect(described_class.total(from: from, to: to)).to eq(Valuation::PortfolioSeries.call(from: from, to: to))
    expect(described_class.total(from: from, to: to, account_ids: [ ledger.id ]))
      .to eq(Valuation::PortfolioSeries.call(from: from, to: to, account_ids: [ ledger.id ]))
    expect(described_class.total(from: from, to: to)[to.to_s]).to eq(1250.0)
  end

  it "carries the flows PortfolioSeries.call_with_flows reports" do
    # A ledger-only holding whose closes stop: it drops out once they go
    # stale, which the engine reports as a flow rather than a loss.
    late = to + Valuation::PortfolioSeries::STALE_CLOSE_DAYS + 5

    shared = described_class.with_flows(from: from, to: late)

    expect(shared).to eq(Valuation::PortfolioSeries.call_with_flows(from: from, to: late))
    expect(shared[:flows]).not_to be_empty
    expect(described_class.with_flows(from: from, to: late, account_ids: [ ledger.id ]))
      .to eq(Valuation::PortfolioSeries.call_with_flows(from: from, to: late, account_ids: [ ledger.id ]))
  end

  context "with a real cache store" do
    around do |example|
      original = Rails.cache
      Rails.cache = ActiveSupport::Cache::MemoryStore.new
      example.run
    ensure
      Rails.cache = original
    end

    it "runs the engine once for every reader of a window, whatever accounts each wants" do
      expect(Valuation::PortfolioSeries).to receive(:call_by_account_with_flows).once.and_call_original

      total   = described_class.total(from: from, to: to)
      account = described_class.by_account(from: from, to: to, account_ids: [ reported.id ])
      described_class.with_flows(from: from, to: to)

      expect(total[to.to_s]).to eq(1250.0)
      expect(account[reported.id][to]).to eq(1000.0)
    end

    it "runs it again once the household's data changes" do
      described_class.total(from: from, to: to)
      create(:investment_transaction, account: ledger, security: bond, transaction_type: purchase,
             quantity: 5, cost_usd: 250, trade_date: Date.new(2026, 6, 4))

      expect(described_class.total(from: from, to: to)[to.to_s]).to eq(1500.0)
    end

    it "keeps households apart" do
      mine  = described_class.total(from: from, to: to)
      other = Current.set(household: Household.create!(name: "Other")) { described_class.total(from: from, to: to) }

      expect(mine[to.to_s]).to eq(1250.0)
      expect(other).to eq({})
    end
  end
end
