require "rails_helper"

RSpec.describe NetWorthHistory, "account groups" do
  let(:broker) { create(:broker) }

  let!(:checking) { create(:account, broker: broker, account_type: "Checking",    balance: 1_000, balance_usd: 1_000) }
  let!(:savings)  { create(:account, broker: broker, account_type: "Savings",     balance: 5_000, balance_usd: 5_000) }
  let!(:card)     { create(:account, broker: broker, account_type: "Credit Card", balance: 400,   balance_usd: 400) }
  let!(:ira)      { create(:account, broker: broker, account_type: "IRA",         balance: 0,     balance_usd: 0) }

  before do
    create(:position_snapshot, account: ira, quantity: 10, price: 200, market_value: 2_000)
  end

  def group(name, *accounts)
    AccountGroups::Save.call(AccountGroup.new, name: name, account_ids: accounts.map(&:id))
  end

  def breakdown(result, name)
    result[:account_groups].find { |row| row[:name] == name }
  end

  describe "the per-group breakdown" do
    it "equals the sum of its accounts' rows, liabilities subtracted" do
      group("Joint", checking, card, ira)
      result = described_class.new.call

      rows = result[:accounts].index_by { |a| a[:id] }
      expected = rows[checking.id][:value] - rows[card.id][:value] + rows[ira.id][:value]
      expect(breakdown(result, "Joint")[:value]).to eq(expected)
      expect(breakdown(result, "Joint")[:value]).to eq(1_000.0 - 400.0 + 2_000.0)
    end

    it "counts an account in two groups once in each, and never twice in one" do
      group("Everyday", checking, card)
      group("Liquid", checking, savings)
      result = described_class.new.call

      expect(breakdown(result, "Everyday")[:value]).to eq(600.0)
      expect(breakdown(result, "Liquid")[:value]).to eq(6_000.0)
      # Household net worth is untouched by how accounts are grouped.
      expect(result[:stats][:net_worth]).to eq(1_000.0 + 5_000.0 - 400.0 + 2_000.0)
    end

    it "lists every group in the household's order, empty ones at zero" do
      group("B", savings)
      group("A")
      result = described_class.new.call

      expect(result[:account_groups].map { |r| r[:name] }).to eq(%w[B A])
      expect(breakdown(result, "A")).to include(value: 0.0, account_ids: [])
    end

    it "leaves hidden accounts out of a group's value" do
      hidden = create(:account, broker: broker, account_type: "Checking", balance: 9_999, balance_usd: 9_999, hidden: true)
      group("Joint", checking, hidden)

      row = breakdown(described_class.new.call, "Joint")
      expect(row[:value]).to eq(1_000.0)
      expect(row[:account_ids]).to eq([ checking.id ])
    end
  end

  describe "scoped to a group's accounts" do
    it "values only those accounts, and the net equals the group's breakdown" do
      joint = group("Joint", checking, card)
      result = described_class.new(account_ids: AccountGroups.account_ids(joint.id)).call

      expect(result[:stats][:net_worth]).to eq(600.0)
      expect(result[:stats][:assets]).to eq(1_000.0)
      expect(result[:stats][:liabilities]).to eq(400.0)
      expect(result[:accounts].map { |a| a[:id] }).to contain_exactly(checking.id, card.id)
      expect(breakdown(result, "Joint")[:value]).to eq(result[:stats][:net_worth])
    end

    it "leaves out what belongs to no account: unlinked loans" do
      create(:loan, original_principal: 50_000, interest_rate: 6.0, start_date: 30.days.ago.to_date)
      joint = group("Joint", checking)

      result = described_class.new(account_ids: AccountGroups.account_ids(joint.id)).call
      expect(result[:loans]).to be_empty
      expect(result[:stats][:net_worth]).to eq(1_000.0)
    end

    it "is empty for an empty group, not the whole household" do
      empty = group("Empty")
      result = described_class.new(account_ids: AccountGroups.account_ids(empty.id)).call

      expect(result[:accounts]).to be_empty
      expect(result[:stats][:net_worth]).to eq(0.0)
    end
  end
end
