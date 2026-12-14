require "rails_helper"

RSpec.describe CoinbaseLedgerRepair do
  let!(:buy_tt)  { create(:transaction_type, :purchase, code: "BUY") }
  let!(:sell_tt) { create(:transaction_type, :sale, code: "SELL") }
  let(:broker)   { Broker.find_or_create_by!(name: "Coinbase") }
  # A real client with stubbed calls: CoinbaseSyncer type-checks the one it holds.
  let(:client) do
    CoinbaseConfiguration.create!(api_key_id: "test-key-id",
                                  api_key_secret: Base64.strict_encode64(SecureRandom.bytes(64)))
    CoinbaseClient.new
  end

  before do
    allow(CoinbaseClient).to receive(:new).and_return(client)
    allow(client).to receive(:account_transactions).and_return("data" => [], "pagination" => {})
  end

  def wallet(id, currency, type: "wallet")
    { "id" => id, "name" => "#{currency} Wallet", "type" => type, "balance" => { "amount" => "0", "currency" => currency } }
  end

  def ledger_account(id) = create(:account, broker: broker, account_number: id)

  def fill(id, amount, currency, product: "ETH-USDC")
    { "id" => id, "type" => "advanced_trade_fill", "status" => "completed", "created_at" => "2026-03-01T00:00:00Z",
      "amount" => { "amount" => amount, "currency" => currency },
      "native_amount" => { "amount" => "6000.00", "currency" => "USD" },
      "advanced_trade_fill" => { "order_side" => "buy", "commission" => "1.91", "product_id" => product } }
  end

  def lists(account_id, txns)
    allow(client).to receive(:account_transactions).with(account_id, anything)
      .and_return("data" => txns, "pagination" => { "next_uri" => nil })
  end

  # As the old syncer booked it: by the order's side, commission on every row.
  def old_row(account, id, security: nil, type: buy_tt, origin: LedgerOrigin::COINBASE)
    create(:investment_transaction, account: account, security: security, transaction_type: type, quantity: 2,
           amount_usd: 6000, commissions_usd: 1.91, source_row_hash: id, origin: origin)
  end

  it "removes a fiat wallet's Coinbase rows and nothing else in it" do
    usd = ledger_account("usd")
    old_row(usd, "fill-usd")
    kept = old_row(usd, "by-hand", origin: LedgerOrigin::MANUAL)
    allow(client).to receive(:accounts).and_return([ wallet("usd", "USD", type: "fiat") ])

    result = described_class.new(dry_run: false).call

    expect(result.removed.map(&:source_row_hash)).to eq([ "fill-usd" ])
    expect(InvestmentTransaction.all).to eq([ kept ])
  end

  it "knows a fiat wallet by its currency when Coinbase sends no type" do
    old_row(ledger_account("usd"), "fill-usd")
    allow(client).to receive(:accounts).and_return([ wallet("usd", "USD", type: nil) ])

    expect { described_class.new(dry_run: false).call }.to change(InvestmentTransaction, :count).by(-1)
  end

  it "turns the coin a trade was paid with into a sale and takes the second commission off" do
    paid = old_row(ledger_account("usdc"), "fill-usdc")
    bought = old_row(ledger_account("eth"), "fill-eth")
    allow(client).to receive(:accounts).and_return([ wallet("usdc", "USDC"), wallet("eth", "ETH") ])
    lists("usdc", [ fill("fill-usdc", "-6001.91", "USDC") ])
    lists("eth", [ fill("fill-eth", "2.0", "ETH") ])

    result = described_class.new(dry_run: false).call

    expect(result.corrected.map { |c| c.row.source_row_hash }).to eq([ "fill-usdc" ])
    expect(paid.reload.transaction_type).to eq(sell_tt)
    expect(paid.commissions_usd).to eq(0)
    expect(bought.reload.transaction_type).to eq(buy_tt)
    expect(bought.commissions_usd).to eq(1.91)
  end

  it "rebuilds the position of a holding it corrects" do
    usdc = create(:security, ticker: "USDC")
    account = ledger_account("usdc")
    create(:investment_transaction, account: account, security: usdc, transaction_type: buy_tt, quantity: 10_000,
           amount_usd: 10_000, cost_usd: 10_000, source_row_hash: "funding", origin: LedgerOrigin::COINBASE)
    create(:investment_transaction, account: account, security: usdc, transaction_type: buy_tt, quantity: BigDecimal("6001.91"),
           amount_usd: 6001.91, cost_usd: 6001.91, commissions_usd: 1.91, source_row_hash: "fill-usdc", origin: LedgerOrigin::COINBASE)
    Positions::Rebuild.call(account: account, security: usdc)
    allow(client).to receive(:accounts).and_return([ wallet("usdc", "USDC") ])
    lists("usdc", [ fill("fill-usdc", "-6001.91", "USDC") ])

    described_class.new(dry_run: false).call

    expect(Position.find_by!(account_id: account.id, security_id: usdc.id).quantity).to eq(BigDecimal("3998.09"))
  end

  it "changes nothing on a dry run, and nothing a second time" do
    old_row(ledger_account("usd"), "fill-usd")
    paid = old_row(ledger_account("usdc"), "fill-usdc")
    allow(client).to receive(:accounts).and_return([ wallet("usd", "USD", type: "fiat"), wallet("usdc", "USDC") ])
    lists("usdc", [ fill("fill-usdc", "-6001.91", "USDC") ])

    dry = described_class.new.call
    expect([ dry.removed.size, dry.corrected.size ]).to eq([ 1, 1 ])
    expect(InvestmentTransaction.count).to eq(2)
    expect(paid.reload.transaction_type).to eq(buy_tt)

    described_class.new(dry_run: false).call
    again = described_class.new(dry_run: false).call
    expect([ again.removed.size, again.corrected.size ]).to eq([ 0, 0 ])
  end

  it "leaves a row Coinbase no longer lists alone" do
    orphan = old_row(ledger_account("usdc"), "gone")
    allow(client).to receive(:accounts).and_return([ wallet("usdc", "USDC") ])

    expect(described_class.new(dry_run: false).call.corrected).to be_empty
    expect(orphan.reload.transaction_type).to eq(buy_tt)
  end
end
