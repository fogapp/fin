require "rails_helper"

RSpec.describe AccountGroup, type: :model do
  describe "validations" do
    it { is_expected.to validate_presence_of(:name) }
    it { is_expected.to validate_length_of(:name).is_at_most(AccountGroup::NAME_MAX) }

    it "rejects a second group of the same name, whatever its case" do
      described_class.create!(name: "Retirement")
      expect(described_class.new(name: "retirement")).not_to be_valid
    end

    it "lets another household use the same name" do
      described_class.create!(name: "Retirement")
      other = create(:household)
      Current.set(household: other) do
        expect(described_class.new(name: "Retirement")).to be_valid
      end
    end
  end

  describe "memberships" do
    let(:account) { create(:account) }
    let(:group)   { described_class.create!(name: "Joint") }

    it "lets an account sit in several groups" do
      other = described_class.create!(name: "Taxable")
      group.accounts << account
      other.accounts << account

      expect(account.reload.account_groups).to contain_exactly(group, other)
    end

    it "holds an account once per group" do
      group.accounts << account
      dup = AccountGroupMembership.new(account_group: group, account: account)
      expect(dup).not_to be_valid
    end

    it "refuses another household's account" do
      foreign = Current.set(household: create(:household)) { create(:account) }
      membership = AccountGroupMembership.new(account_group: group, account_id: foreign.id)

      expect(membership).not_to be_valid
      expect(membership.errors[:account]).to include("must belong to this household")
    end

    it "never deletes accounts when the group is deleted" do
      group.accounts << account
      group.destroy!

      expect(Account.exists?(account.id)).to be(true)
      expect(AccountGroupMembership.where(account_id: account.id)).to be_empty
    end

    it "drops a deleted account from its groups and keeps the group" do
      group.accounts << account
      account.destroy!

      expect(described_class.exists?(group.id)).to be(true)
      expect(group.reload.accounts).to be_empty
    end
  end

  it "orders by position, then age" do
    late  = described_class.create!(name: "B", position: 1)
    early = described_class.create!(name: "A", position: 0)
    expect(described_class.ordered).to eq([ early, late ])
  end
end
