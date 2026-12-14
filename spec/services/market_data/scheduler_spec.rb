require "rails_helper"

RSpec.describe MarketData::Scheduler do
  let(:account) { create(:account) }

  def scheduler(budgets = { MarketData::Provider::AlphaVantage => 10, MarketData::Provider::CoinGecko => 10 })
    described_class.new(budgets: budgets, pace: false)
  end

  def hold!(security)
    create(:position_snapshot, account: account, security: security,
           as_of_date: Date.current, quantity: 1,
           source_row_hash: "csv-#{security.id}")
  end

  before { allow(MarketData::Router).to receive(:provider_instance).and_call_original }

  def stub_provider(provider_key, klass)
    fake = instance_double(klass, sync_candles: 1)
    allow(MarketData::Router).to receive(:provider_instance).with(provider_key).and_return(fake)
    fake
  end

  it "routes crypto to coin_gecko and equities to alpha_vantage, creating links" do
    coin  = create(:security, ticker: "BTC", instrument_class: "crypto")
    stock = create(:security, ticker: "AAPL", instrument_class: "equity")
    hold!(coin)
    hold!(stock)
    av = stub_provider(MarketData::Provider::AlphaVantage, MarketData::Providers::AlphaVantage)
    cg = stub_provider(MarketData::Provider::CoinGecko, MarketData::Providers::CoinGecko)

    result = scheduler.run

    expect(result.synced).to eq(2)
    expect(av).to have_received(:sync_candles).with(stock, anything, full: true, since: nil)
    expect(cg).to have_received(:sync_candles).with(coin, anything, full: true, since: nil)
    expect(InstrumentDataLink.pluck(:provider))
      .to contain_exactly(MarketData::Provider::AlphaVantage, MarketData::Provider::CoinGecko)
  end

  it "syncs dormant instruments never — only held, watched, and benchmarks" do
    held      = create(:security, ticker: "AAPL", instrument_class: "equity")
    watched   = create(:security, ticker: "MSFT", instrument_class: "equity")
    benchmark = create(:security, ticker: "SPY", instrument_class: "etf")
    _dormant  = create(:security, ticker: "JUNK", instrument_class: "equity")
    hold!(held)
    SecurityWatch.create!(security: watched, household: Current.household)
    av = stub_provider(MarketData::Provider::AlphaVantage, MarketData::Providers::AlphaVantage)

    scheduler.run

    synced = []
    expect(av).to have_received(:sync_candles).exactly(3).times do |sec, *|
      synced << sec.ticker
    end
    expect(synced).to contain_exactly("AAPL", "MSFT", "SPY")
  end

  it "spends the provider budget on benchmarks, then the watchlist, then holdings by position size" do
    small     = create(:security, ticker: "DUST", instrument_class: "equity")
    large     = create(:security, ticker: "AAPL", instrument_class: "equity")
    watched   = create(:security, ticker: "MSFT", instrument_class: "equity")
    benchmark = create(:security, ticker: "SPY", instrument_class: "etf")
    hold!(small).update!(market_value: 5)
    hold!(large).update!(market_value: 50_000)
    SecurityWatch.create!(security: watched, household: Current.household)
    av = stub_provider(MarketData::Provider::AlphaVantage, MarketData::Providers::AlphaVantage)
    order = []
    allow(av).to receive(:sync_candles) { |sec, *| order << sec.ticker; 1 }

    result = scheduler(MarketData::Provider::AlphaVantage => 3).run

    expect(order).to eq([ benchmark.ticker, watched.ticker, large.ticker ])
    expect(result.deferred).to eq(1)
  end

  it "backs off failing links exponentially and records failures" do
    sec = create(:security, ticker: "BAD", instrument_class: "equity")
    hold!(sec)
    av = stub_provider(MarketData::Provider::AlphaVantage, MarketData::Providers::AlphaVantage)
    allow(av).to receive(:sync_candles).and_raise(RuntimeError, "boom")

    result = scheduler.run
    expect(result.failed).to eq(1)

    link = InstrumentDataLink.sole
    expect(link.consecutive_failures).to eq(1)
    expect(link.last_error).to match(/boom/)
    expect(link.in_backoff?).to be(true)

    # In backoff → skipped, provider not called again
    result2 = scheduler.run
    expect(result2.backoff).to eq(1)
    expect(av).to have_received(:sync_candles).once
  end

  it "treats a provider rate limit as provider-wide: zeroes the budget, no link failure, no sync stamp" do
    AlphaVantage::Client # load the module so its error classes are defined
    a = create(:security, ticker: "AAA", instrument_class: "equity")
    b = create(:security, ticker: "BBB", instrument_class: "equity")
    hold!(a)
    hold!(b)
    av = stub_provider(MarketData::Provider::AlphaVantage, MarketData::Providers::AlphaVantage)
    allow(av).to receive(:sync_candles).and_raise(AlphaVantage::RateLimitError, "throttled")

    result = scheduler.run

    # Budget zeroed after the first hit — the second instrument never burns a call.
    expect(av).to have_received(:sync_candles).once
    expect(result.deferred).to eq(2)
    expect(result.failed).to eq(0)
    # No link is punished into backoff, and staleness stays visible.
    expect(InstrumentDataLink.pluck(:consecutive_failures)).to all(eq(0))
    expect(Security.where.not(last_synced_at: nil)).to be_empty
  end

  it "never stamps last_synced_at on a per-instrument failure" do
    sec = create(:security, ticker: "BAD", instrument_class: "equity")
    hold!(sec)
    av = stub_provider(MarketData::Provider::AlphaVantage, MarketData::Providers::AlphaVantage)
    allow(av).to receive(:sync_candles).and_raise(RuntimeError, "boom")

    scheduler.run

    expect(sec.reload.last_synced_at).to be_nil
    expect(InstrumentDataLink.sole.consecutive_failures).to eq(1)
  end

  it "requests a full backfill only when the instrument has no candles" do
    sec = create(:security, ticker: "AAPL", instrument_class: "equity")
    hold!(sec)
    Candle.create!(security: sec, date: Date.current - 20, close: 100, currency: "USD", source: "alpha_vantage")
    av = stub_provider(MarketData::Provider::AlphaVantage, MarketData::Providers::AlphaVantage)

    scheduler.run

    expect(av).to have_received(:sync_candles).with(sec, anything, full: false, since: Date.current - 20)
  end

  it "never syncs unpriceable classes (bonds, cash)" do
    bond = create(:security, ticker: "BOND1", instrument_class: "bond")
    hold!(bond)
    av = stub_provider(MarketData::Provider::AlphaVantage, MarketData::Providers::AlphaVantage)

    result = scheduler.run

    expect(result.synced).to eq(0)
    expect(av).not_to have_received(:sync_candles)
    expect(InstrumentDataLink.count).to eq(0)
  end

  describe "recently sold instruments" do
    let(:sale_type) { create(:transaction_type, :sale) }

    def trade!(security, date)
      create(:investment_transaction, account: account, security: security, trade_date: date, quantity: 5,
                                      transaction_type: sale_type)
    end

    it "backfills history once for instruments traded in the last two years" do
      sold    = create(:security, ticker: "MSCI", instrument_class: "equity")
      ancient = create(:security, ticker: "OLD", instrument_class: "equity")
      trade!(sold, Date.current - 200)
      trade!(ancient, Date.current - (3 * 365))
      av = stub_provider(MarketData::Provider::AlphaVantage, MarketData::Providers::AlphaVantage)

      scheduler.run

      expect(av).to have_received(:sync_candles).once
      expect(av).to have_received(:sync_candles).with(sold, anything, full: true, since: nil)
    end

    it "stops once provider history exists, or the provider answered with none" do
      priced  = create(:security, ticker: "TER", instrument_class: "equity")
      empty   = create(:security, ticker: "SMNEY", instrument_class: "equity")
      trade!(priced, Date.current - 30)
      trade!(empty, Date.current - 30)
      Candle.create!(security: priced, date: Date.current - 40, close: 100, currency: "USD", source: "alpha_vantage")
      InstrumentDataLink.create!(security: empty, capability: MarketData::Capability::Candles,
                                 provider: MarketData::Provider::AlphaVantage, last_success_at: 1.day.ago)
      av = stub_provider(MarketData::Provider::AlphaVantage, MarketData::Providers::AlphaVantage)

      scheduler.run

      expect(av).not_to have_received(:sync_candles)
    end
  end

  it "requests a full backfill when the only candles are custodian-reported" do
    sec = create(:security, ticker: "AAPL", instrument_class: "equity")
    hold!(sec)
    Candle.create!(security: sec, date: Date.current, close: 100, currency: "USD", source: MarketData::CustodianPrices::SOURCE)
    av = stub_provider(MarketData::Provider::AlphaVantage, MarketData::Providers::AlphaVantage)

    scheduler.run

    expect(av).to have_received(:sync_candles).with(sec, anything, full: true, since: nil)
  end

  it "reads every instrument's link in one query, not one per instrument" do
    securities = %w[AAPL MSFT NVDA].map { |t| create(:security, ticker: t, instrument_class: "equity") }
    securities.each { |s| hold!(s) }
    stub_provider(MarketData::Provider::AlphaVantage, MarketData::Providers::AlphaVantage)
    scheduler.run # pins the links

    queries = count_queries { scheduler.run }

    link_reads = queries.grep(/SELECT "instrument_data_links".* FROM "instrument_data_links"/)
    expect(link_reads.size).to eq(1)
    expect(link_reads.first).to include("IN (")
  end

  describe "only instruments that are due" do
    # Thursday 2026-11-19, 20:00 New York: the 17:30 refresh point has passed.
    let(:thursday_evening) { Time.find_zone("America/New_York").local(2026, 11, 19, 20, 0) }
    let(:sec) { create(:security, ticker: "AAPL", instrument_class: "equity") }
    let(:av)  { stub_provider(MarketData::Provider::AlphaVantage, MarketData::Providers::AlphaVantage) }

    before do
      hold!(sec)
      av
    end

    def candle!(date)
      Candle.create!(security: sec, date: date, close: 100, currency: "USD", source: "alpha_vantage")
    end

    it "costs nothing to run again: a second run right after a sync finds nothing due" do
      travel_to(thursday_evening) do
        expect(scheduler.run).to have_attributes(synced: 1, fresh: 0)

        candle!(Date.new(2026, 11, 19)) # what the sync wrote
        second = scheduler.run

        expect(second).to have_attributes(synced: 0, fresh: 1)
        expect(second.attempted?).to be(false)
        expect(av).to have_received(:sync_candles).once
      end
    end

    it "syncs again once the next refresh point passes" do
      candle!(Date.new(2026, 11, 18))
      sec.update_column(:last_synced_at, thursday_evening - 1.day)

      travel_to(thursday_evening) { expect(scheduler.run.synced).to eq(1) }
    end

    it "leaves an instrument alone at the morning point when the evening sync already got the close" do
      candle!(Date.new(2026, 11, 19))
      sec.update_column(:last_synced_at, thursday_evening)

      travel_to(thursday_evening + 12.hours) { expect(scheduler.run).to have_attributes(synced: 0, fresh: 1) }
    end

    it "retries at the morning point when the evening sync came back without the session's close" do
      candle!(Date.new(2026, 11, 18)) # a fund whose NAV wasn't published yet
      sec.update_column(:last_synced_at, thursday_evening)

      travel_to(thursday_evening + 12.hours) { expect(scheduler.run.synced).to eq(1) }
    end

    it "does not ask again over a weekend" do
      candle!(Date.new(2026, 11, 20))
      sec.update_column(:last_synced_at, Time.find_zone("America/New_York").local(2026, 11, 20, 18, 0))

      travel_to(Time.find_zone("America/New_York").local(2026, 11, 22, 15, 0)) do
        expect(scheduler.run).to have_attributes(synced: 0, fresh: 1)
      end
    end
  end

  describe "instruments a provider doesn't price" do
    let(:sec) { create(:security, ticker: "CHKN", instrument_class: "equity") }
    let(:av)  { stub_provider(MarketData::Provider::AlphaVantage, MarketData::Providers::AlphaVantage) }

    before { hold!(sec) }

    it "treats an empty answer as a failure, not a success that is retried forever" do
      allow(av).to receive(:sync_candles).and_return(0)

      result = scheduler.run

      expect(result).to have_attributes(synced: 0, failed: 1)
      expect(InstrumentDataLink.sole).to have_attributes(consecutive_failures: 1, last_success_at: nil)
      expect(sec.reload.last_synced_at).to be_nil
    end

    it "disables the link after repeated permanent answers and stops asking" do
      allow(av).to receive(:sync_candles).and_return(0)

      InstrumentDataLink::DISABLE_AFTER.times do
        scheduler.run
        InstrumentDataLink.sole.update_column(:last_attempt_at, 2.days.ago) # past the backoff
      end
      expect(InstrumentDataLink.sole.disabled).to be(true)

      expect(scheduler.run).to have_attributes(disabled: 1, synced: 0, failed: 0)
      expect(av).to have_received(:sync_candles).exactly(InstrumentDataLink::DISABLE_AFTER).times
    end

    it "never disables a link over transient failures" do
      allow(av).to receive(:sync_candles).and_raise(RuntimeError, "connection reset")

      (InstrumentDataLink::DISABLE_AFTER + 2).times do
        scheduler.run
        InstrumentDataLink.sole.update_column(:last_attempt_at, 2.days.ago)
      end

      expect(InstrumentDataLink.sole.disabled).to be(false)
    end
  end

  describe "crypto pinned to Tiingo" do
    let(:tiingo) { instance_double(MarketData::Providers::Tiingo) }
    let(:btc)    { create(:security, ticker: "BTC", instrument_class: "crypto") }
    let(:junk)   { create(:security, ticker: "MINKY", instrument_class: "crypto") }

    before do
      allow(Tiingo).to receive(:configured?).and_return(true)
      allow(MarketData::Providers::Tiingo).to receive(:new).and_return(tiingo)
      [ btc, junk ].each do |security|
        hold!(security)
        Candle.create!(security: security, date: Date.current - 3, close: 1, currency: "USD", source: "tiingo")
      end
    end

    it "tops up every token with history in one batched request" do
      allow(tiingo).to receive(:sync_crypto_batch).and_return([ btc ])

      result = described_class.new(budgets: { MarketData::Provider::Tiingo => 5 }, pace: false).run

      expect(tiingo).to have_received(:sync_crypto_batch).once
      expect(result).to have_attributes(synced: 1, failed: 1)
      expect(btc.reload.last_synced_at).to be_present
      # The token Tiingo left out of its answer is one it doesn't price.
      junk_link = InstrumentDataLink.find_by(security_id: junk.id)
      expect(junk_link).to have_attributes(consecutive_failures: 1, last_error: /no prices for MINKY/)
    end

    it "backs the batch off on a failed request instead of aborting the run" do
      allow(tiingo).to receive(:sync_crypto_batch)
        .and_raise(Tiingo::Error, "Tiingo HTTP request failed (Net::OpenTimeout): execution expired")

      result = described_class.new(budgets: { MarketData::Provider::Tiingo => 5 }, pace: false).run

      expect(result).to have_attributes(synced: 0, failed: 2)
      expect(InstrumentDataLink.where(security_id: [ btc.id, junk.id ]))
        .to all(have_attributes(consecutive_failures: 1, disabled: false, last_error: /OpenTimeout/))
      expect(btc.reload.last_synced_at).to be_nil
    end
  end

  describe "the shared provider allowance" do
    around do |example|
      MarketData::Quota.store = ActiveSupport::Cache::MemoryStore.new
      example.run
    ensure
      MarketData::Quota.store = nil
    end

    it "leaves a reserve of the hour's requests for interactive calls" do
      allow(Tiingo).to receive(:configured?).and_return(true)
      securities = Array.new(3) { |i| create(:security, ticker: "T#{i}", instrument_class: "equity") }
      securities.each { |security| hold!(security) }
      tiingo = stub_provider(MarketData::Provider::Tiingo, MarketData::Providers::Tiingo)
      limit = MarketData::Quota.limits(MarketData::Provider::Tiingo).fetch(:hour)
      reserve = described_class::RESERVE.fetch(MarketData::Provider::Tiingo)
      # All but two of the spendable requests are already used this hour.
      (limit - reserve - 2).times { MarketData::Quota.record(MarketData::Provider::Tiingo) }

      result = described_class.new(pace: false).run

      expect(tiingo).to have_received(:sync_candles).twice
      expect(result).to have_attributes(synced: 2, deferred: 1)
    end

    it "spends nothing while the provider has us blocked" do
      allow(Tiingo).to receive(:configured?).and_return(true)
      hold!(create(:security, ticker: "AAPL", instrument_class: "equity"))
      tiingo = stub_provider(MarketData::Provider::Tiingo, MarketData::Providers::Tiingo)
      MarketData::Quota.block!(MarketData::Provider::Tiingo)

      result = described_class.new(pace: false).run

      expect(tiingo).not_to have_received(:sync_candles)
      expect(result.deferred).to eq(1)
    end
  end
end
