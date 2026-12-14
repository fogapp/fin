require "rails_helper"

RSpec.describe AccountGroups do
  let(:ira)  { create(:account, name: "Roth IRA") }
  let(:k401) { create(:account, name: "401(k)") }

  describe ".account_ids" do
    it "is nil (the whole household) for a blank id" do
      expect(described_class.account_ids(nil)).to be_nil
      expect(described_class.account_ids("")).to be_nil
    end

    it "is the group's members" do
      group = AccountGroups::Save.call(AccountGroup.new, name: "Retirement", account_ids: [ ira.id, k401.id ])
      expect(described_class.account_ids(group.id)).to contain_exactly(ira.id, k401.id)
    end

    it "is empty, not nil, for an empty group" do
      group = AccountGroups::Save.call(AccountGroup.new, name: "Empty")
      expect(described_class.account_ids(group.id)).to eq([])
    end

    it "raises for an unknown group or another household's" do
      foreign = Current.set(household: create(:household)) { AccountGroup.create!(name: "Theirs") }

      expect { described_class.account_ids(SecureRandom.uuid) }.to raise_error(ActiveRecord::RecordNotFound)
      expect { described_class.account_ids(foreign.id) }.to raise_error(ActiveRecord::RecordNotFound)
    end
  end

  describe AccountGroups::Save do
    it "appends a new group to the household's order" do
      first  = described_class.call(AccountGroup.new, name: "Retirement")
      second = described_class.call(AccountGroup.new, name: "  Taxable ")

      expect([ first.position, second.position ]).to eq([ 0, 1 ])
      expect(second.name).to eq("Taxable")
    end

    it "replaces the membership with the given list" do
      group = described_class.call(AccountGroup.new, name: "Retirement", account_ids: [ ira.id ])
      described_class.call(group, account_ids: [ k401.id, k401.id ])

      expect(group.reload.accounts).to contain_exactly(k401)
    end

    it "leaves the membership alone when no list is given" do
      group = described_class.call(AccountGroup.new, name: "Retirement", account_ids: [ ira.id ])
      described_class.call(group, name: "Retirement accounts")

      expect(group.reload.accounts).to contain_exactly(ira)
      expect(group.name).to eq("Retirement accounts")
    end

    it "refuses another household's account and saves nothing" do
      foreign = Current.set(household: create(:household)) { create(:account) }

      expect {
        described_class.call(AccountGroup.new, name: "Retirement", account_ids: [ ira.id, foreign.id ])
      }.to raise_error(ActiveRecord::RecordNotFound)
      expect(AccountGroup.count).to eq(0)
    end
  end

  describe AccountGroups::Reorder do
    it "sets positions in the given order" do
      a = AccountGroups::Save.call(AccountGroup.new, name: "A")
      b = AccountGroups::Save.call(AccountGroup.new, name: "B")
      c = AccountGroups::Save.call(AccountGroup.new, name: "C")

      described_class.call([ c.id, a.id, b.id ])

      expect(AccountGroup.ordered.map(&:name)).to eq(%w[C A B])
    end

    it "refuses a list that leaves a group out or repeats one" do
      a = AccountGroups::Save.call(AccountGroup.new, name: "A")
      b = AccountGroups::Save.call(AccountGroup.new, name: "B")

      expect { described_class.call([ a.id ]) }.to raise_error(described_class::Mismatch)
      expect { described_class.call([ a.id, a.id ]) }.to raise_error(described_class::Mismatch)
      expect(AccountGroup.ordered).to eq([ a, b ])
    end
  end
end
