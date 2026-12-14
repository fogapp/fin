require "rails_helper"

RSpec.describe TransactionLinks::Add do
  let(:txn)   { create(:cash_transaction) }
  let(:attrs) { { app: "stamp", label: "Receipt", url: "https://stamp.example/m/1", source_key: "receipt:1" } }

  def add(to: txn, source_app: "clerk", **changes)
    described_class.call(to, attrs.merge(changes), source_app: source_app, by: Current.user)
  end

  it "creates the link, stamped with the source app and who did it" do
    result = add

    expect(result.created).to be(true)
    expect(result.link).to have_attributes(source_app: "clerk", source_key: "receipt:1", created_by: Current.user,
      cash_transaction: txn, household: txn.household)
  end

  it "answers the existing link for a repeat" do
    first = add.link
    again = add(label: "Changed")

    expect(again.created).to be(false)
    expect(again.link).to eq(first)
    expect(first.reload.label).to eq("Receipt")
  end

  describe "losing a race on the unique index" do
    # Both requests looked, neither found a link, both insert: the index
    # refuses the second, which must then answer the first's link.
    def lose_the_race_to(winner)
      calls = 0
      allow(described_class).to receive(:find_existing).and_wrap_original do |original, *args|
        calls += 1
        if calls == 1
          winner.call
          nil
        else
          original.call(*args)
        end
      end
    end

    it "answers the winner's link, not an error, and leaves one row" do
      winner = nil
      lose_the_race_to(-> { winner = create(:transaction_link, cash_transaction: txn, source_app: "clerk", source_key: "receipt:1") })

      result = add

      expect(result.created).to be(false)
      expect(result.link).to eq(winner)
      expect(TransactionLink.where(source_key: "receipt:1").count).to eq(1)
      expect(ActivityEntry.where(source: "transaction_link")).not_to exist
    end

    it "is refused by the index for a person's links too, whose source_app is null" do
      winner = nil
      lose_the_race_to(-> { winner = create(:transaction_link, cash_transaction: txn, source_app: nil, source_key: "receipt:1") })

      result = add(source_app: nil)

      expect(result.created).to be(false)
      expect(result.link).to eq(winner)
    end

    it "raises KeyTaken when the winner put the key on another transaction" do
      other = create(:cash_transaction)
      lose_the_race_to(-> { create(:transaction_link, cash_transaction: other, source_app: "clerk", source_key: "receipt:1") })

      expect { add }.to raise_error(TransactionLinks::Add::KeyTaken, /#{other.id}/)
      expect(txn.transaction_links.count).to eq(0)
    end
  end

  it "has the database refuse a duplicate (household, source_app, source_key) outright" do
    create(:transaction_link, cash_transaction: txn, source_app: "clerk", source_key: "k")
    expect { create(:transaction_link, source_app: "clerk", source_key: "k") }.to raise_error(ActiveRecord::RecordNotUnique)
  end

  it "lets any number of links go without a key" do
    expect { 3.times { add(source_key: nil) } }.to change(TransactionLink, :count).by(3)
  end

  it "holds the cap under the transaction's lock" do
    create_list(:transaction_link, 19, cash_transaction: txn)
    expect(txn).to receive(:with_lock).with(requires_new: true).twice.and_call_original

    add(source_key: "a")
    expect { add(source_key: "b") }.to raise_error(ActiveRecord::RecordInvalid, /at most 20 links/)
  end
end
