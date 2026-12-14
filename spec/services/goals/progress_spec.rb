require "rails_helper"

RSpec.describe Goals::Progress do
  let(:today)    { Date.new(2026, 11, 15) }
  let(:hysa)     { create(:account, name: "HYSA", account_type: "Savings", balance: 12_000) }
  let(:checking) { create(:account, name: "Checking", account_type: "Checking", balance: 5_000) }

  # A confirmed checking → HYSA (or reverse) pair on `date`.
  def transfer(amount, on:, from: checking, to: hysa, confirmed: true, kind: "transfer")
    out = create(:cash_transaction, :bank, account: from, amount: -amount, transaction_date: on)
    into = create(:cash_transaction, :bank, account: to, amount: amount, transaction_date: on)
    Transfer.create!(amount: amount, kind: kind,
                     from_transaction_type: "CashTransaction", from_transaction_id: out.id,
                     to_transaction_type: "CashTransaction", to_transaction_id: into.id,
                     confirmed_at: confirmed ? Time.current : nil)
  end

  def goal(target: 30_000, target_date: nil, links: [ { account: hysa } ])
    SavingsGoal.new(name: "Emergency fund", target_amount: target, target_date: target_date).tap do |g|
      links.each { |attrs| g.goal_accounts.build(attrs) }
      g.save!
    end
  end

  def progress_for(goal)
    described_class.for([ goal ], today: today).fetch(goal.id)
  end

  before do
    # $1,000 a month into the HYSA, May–October; $600 back out in October.
    (5..10).each { |m| transfer(1_000, on: Date.new(2026, m, 3)) }
    transfer(600, on: Date.new(2026, 10, 20), from: hysa, to: checking)
    # Noise that must not count: an unconfirmed candidate, and a card payment.
    transfer(9_999, on: Date.new(2026, 9, 9), confirmed: false)
    transfer(250, on: Date.new(2026, 9, 12), kind: "credit_card_payment")
    # A one-sided transfer from checking to the HYSA as counterparty, this month.
    out = create(:cash_transaction, :bank, account: checking, amount: -300, transaction_date: Date.new(2026, 11, 2))
    Transfer.create!(amount: 300, from_transaction_type: "CashTransaction", from_transaction_id: out.id,
                     counterparty_account: hysa, confirmed_at: Time.current)
  end

  it "counts the linked balance and nets confirmed transfers in and out by month" do
    row = progress_for(goal)

    expect(row).to include(current_amount: 12_000.0, remaining_amount: 18_000.0, percent: 40.0)
    history = row[:contribution_history].to_h { |h| [ h[:month], h[:amount] ] }
    expect(history.keys.first).to eq("2025-12")
    expect(history.keys.last).to eq("2026-11")
    expect(history).to include("2026-05" => 1_000.0, "2026-09" => 1_000.0, "2026-10" => 400.0, "2026-11" => 300.0)
  end

  it "takes the rate from the last six closed months, leaving the current month out" do
    # May–Sep 1,000 each + October's net 400, over six months.
    expect(progress_for(goal)[:monthly_contribution_rate]).to eq(900.0)
  end

  it "projects completion at the current rate" do
    # 18,000 left at 900/month is 20 months from November 2026.
    expect(progress_for(goal)[:projected_completion]).to eq("2028-07")
  end

  context "with a target date" do
    it "is behind when the rate falls short of what the date requires" do
      row = progress_for(goal(target_date: Date.new(2027, 11, 30)))
      expect(row).to include(required_monthly: 1_500.0, status: "behind")
    end

    it "is on track when the rate covers it" do
      row = progress_for(goal(target_date: Date.new(2028, 11, 30)))
      expect(row).to include(required_monthly: 750.0, status: "on_track")
    end

    it "is behind, needing the whole remainder, once the date has passed" do
      row = progress_for(goal(target_date: Date.new(2026, 6, 1)))
      expect(row).to include(required_monthly: 18_000.0, status: "behind")
    end
  end

  it "has no required amount or projection once reached" do
    row = progress_for(goal(target: 10_000, target_date: Date.new(2027, 1, 1)))
    expect(row).to include(status: "reached", remaining_amount: 0.0, required_monthly: nil, projected_completion: nil)
  end

  it "reports no_target_date for an open-ended goal" do
    expect(progress_for(goal)[:status]).to eq("no_target_date")
  end

  describe "allocations" do
    it "counts a share of the balance and of the transfers" do
      row = progress_for(goal(links: [ { account: hysa, allocation: "share", share_percent: 50 } ]))
      expect(row).to include(current_amount: 6_000.0, monthly_contribution_rate: 450.0)
      expect(row[:accounts].first).to include(allocation: "share", share_percent: 50.0, balance: 12_000.0, counted: 6_000.0)
    end

    it "caps a fixed earmark at its amount, and stops counting transfers once it's full" do
      row = progress_for(goal(links: [ { account: hysa, allocation: "fixed", fixed_amount: 10_000 } ]))
      expect(row).to include(current_amount: 10_000.0, monthly_contribution_rate: 0.0)
    end

    it "counts transfers into a fixed earmark that is still filling" do
      row = progress_for(goal(links: [ { account: hysa, allocation: "fixed", fixed_amount: 20_000 } ]))
      expect(row).to include(current_amount: 12_000.0, monthly_contribution_rate: 900.0)
    end
  end

  it "ignores money moving between two accounts of the same goal" do
    row = progress_for(goal(links: [ { account: hysa }, { account: checking } ]))
    expect(row[:current_amount]).to eq(17_000.0)
    expect(row[:contribution_history].sum { |h| h[:amount] }).to eq(0.0)
  end

  it "never counts a negative balance" do
    hysa.update!(balance: -50)
    expect(progress_for(goal)[:current_amount]).to eq(0.0)
  end
end
