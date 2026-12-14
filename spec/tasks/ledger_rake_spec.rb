require "rails_helper"
require "rake"

RSpec.describe "ledger repair tasks" do
  before(:all) do
    Rails.application.load_tasks if Rake::Task.tasks.none? { |t| t.name == "ledger:remove_cash_duplicate" }
  end

  def run(name, *args, apply: false)
    task = Rake::Task[name]
    task.reenable
    previous = ENV["APPLY"]
    ENV["APPLY"] = apply ? "1" : nil
    task.invoke(*args)
  ensure
    ENV["APPLY"] = previous
  end

  describe "ledger:remove_cash_duplicate" do
    let(:account) { create(:account, name: "Family Checking") }
    let!(:posted) do
      create(:cash_transaction, account: account, transaction_date: Date.new(2026, 6, 19), amount: -1400,
             description: "Zelle payment to Susana Catala 29585077922")
    end
    let!(:copy) do
      create(:cash_transaction, account: account, transaction_date: Date.new(2026, 6, 19), amount: -1400,
             description: "ZELLE PAYMENT TO SUSANA CATALA 29585077922")
    end

    it "shows the row and its twin, and removes nothing without APPLY" do
      expect { run("ledger:remove_cash_duplicate", copy.id) }
        .to output(/remove  #{copy.id}.*\n  keep    #{posted.id}.*\nDry run/).to_stdout
      expect(CashTransaction.count).to eq(2)
    end

    it "removes the named row and keeps its twin" do
      expect { run("ledger:remove_cash_duplicate", copy.id, apply: true) }.to output(/Removed\./).to_stdout
      expect(CashTransaction.all).to eq([ posted ])
    end

    it "refuses a row nothing else matches" do
      lone = create(:cash_transaction, account: account, transaction_date: Date.new(2026, 6, 26), amount: -1400,
                    description: "Zelle payment to Susana Catala 29678675536")

      expect { run("ledger:remove_cash_duplicate", lone.id, apply: true) }
        .to raise_error(SystemExit).and output(/Not removed: nothing else in Family Checking matches it/).to_stderr
      expect(CashTransaction.count).to eq(3)
    end
  end

  describe "coinbase:repair" do
    it "reports what the repair found for a household with Coinbase configured" do
      household = Current.household || create(:household)
      allow(Coinbase).to receive(:configured?).and_return(true)
      row = Current.set(household: household) do
        create(:investment_transaction, account: create(:account, name: "USD Wallet"), amount_usd: 100, commissions_usd: 1.5)
      end
      repair = instance_double(CoinbaseLedgerRepair, call: CoinbaseLedgerRepair::Result.new(removed: [ row ], corrected: []))
      allow(CoinbaseLedgerRepair).to receive(:new).with(dry_run: true).and_return(repair)

      expect { run("coinbase:repair") }
        .to output(/1 fiat-wallet rows to remove, 0 rows to correct\n  remove  USD Wallet: 1 x .*commission counted twice: 1\.50\nDry run/m).to_stdout
    end
  end

  describe "plaid:prune_reissued" do
    it "lists the surplus and what Plaid itself reports twice" do
      item = create(:plaid_item, institution_name: "Chase")
      account = create(:account, name: "Global")
      row = create(:investment_transaction, account: account, trade_date: Date.new(2026, 10, 19), amount_usd: 1568.70,
                   description: "ADVISORY FEE")
      txn = double(date: Date.new(2026, 10, 19), amount: 1568.70, name: "ADVISORY FEE")
      twice = [ Plaid::InvestmentTransactionSync::Candidate.new(txn: txn, account: account, security: nil),
                Plaid::InvestmentTransactionSync::Candidate.new(txn: txn, account: account, security: create(:security, ticker: "CASH")) ]
      result = Plaid::PruneReissuedInvestmentTransactions::Result.new(plaid_rows: 2, surplus: [ row ], removed: 0, repeats: [ [ twice, 3 ] ],
                                                                         doubled: [ Plaid::DoubledFeed::Stretch.new(account: account, month: Date.new(2026, 10, 1)) ],
                                                                         dropped: [])
      allow(Plaid::PruneReissuedInvestmentTransactions).to receive(:new).with(item, dry_run: true)
        .and_return(instance_double(Plaid::PruneReissuedInvestmentTransactions, call: result))

      expect { run("plaid:prune_reissued") }.to output(
        /Chase: Plaid reports 2 rows, 1 surplus.*2026-10-19 Global: 1 x 1568\.7 ADVISORY FEE.*One of each is kept:\n    Global: 2026-10\n.*kept as Plaid reports them:\n    2026-10-19 Global: 2 x 1568\.7 ADVISORY FEE \(1 no security, 1 CASH; ledger holds 3\)\nDry run/m
      ).to_stdout
    end
  end
end
