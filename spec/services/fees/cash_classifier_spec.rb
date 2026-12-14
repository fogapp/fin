require "rails_helper"

RSpec.describe Fees::CashClassifier do
  def classify(description, amount: -10, raw_category: nil, category_name: nil, memo: nil)
    described_class.classify(amount: amount, description: description, memo: memo,
                             raw_category: raw_category, category_name: category_name)
  end

  {
    "OVERDRAFT ITEM FEE"                        => Fees::Kind::Overdraft,
    "NSF RETURNED ITEM FEE"                     => Fees::Kind::InsufficientFunds,
    "FOREIGN TRANSACTION FEE"                   => Fees::Kind::ForeignTransaction,
    "INTL TRANSACTION FEE"                      => Fees::Kind::ForeignTransaction,
    "NON-NETWORK ATM WITHDRAWAL"                => Fees::Kind::Atm,
    "ATM SURCHARGE 7-ELEVEN"                    => Fees::Kind::Atm,
    "LATE FEE - PAYMENT PAST DUE"               => Fees::Kind::Late,
    "PURCHASE INTEREST CHARGE"                  => Fees::Kind::Interest,
    "MONTHLY MAINTENANCE FEE"                   => Fees::Kind::Maintenance,
    "BALANCE TRANSFER FEE"                      => Fees::Kind::CashAdvance,
    "ANNUAL MEMBERSHIP FEE"                     => Fees::Kind::Annual,
    "OUTGOING WIRE FEE"                         => Fees::Kind::Wire
  }.each do |description, kind|
    it "reads #{description.inspect} as #{kind.serialize}" do
      expect(classify(description)).to have_attributes(kind: kind, refund: false)
    end
  end

  it "leaves merchant fees that merely say fee alone" do
    expect(classify("CITY OF OAKLAND PARKING FEE")).to be_nil
    expect(classify("BLUE BOTTLE COFFEE")).to be_nil
  end

  it "trusts Plaid's category and refines its catch-all bucket by the wording" do
    expect(classify("SERVICE CHARGE", raw_category: "BANK_FEES_OVERDRAFT_FEES").kind).to eq(Fees::Kind::Overdraft)
    expect(classify("WIRE FEE", raw_category: "BANK_FEES_OTHER_BANK_FEES").kind).to eq(Fees::Kind::Wire)
    expect(classify("ACCOUNT ADJ", raw_category: "BANK_FEES_OTHER_BANK_FEES").kind).to eq(Fees::Kind::OtherBank)
  end

  it "counts a row filed under a fee category" do
    expect(classify("CHASE ADJ", category_name: "Bank Fees").kind).to eq(Fees::Kind::OtherBank)
  end

  it "counts a credit only when it reads as a fee coming back" do
    expect(classify("LATE FEE REVERSAL", amount: 29)).to have_attributes(kind: Fees::Kind::Late, refund: true)
    expect(classify("INTEREST EARNED", amount: 3)).to be_nil
    expect(classify("PURCHASE INTEREST CHARGE", amount: 12)).to be_nil
  end
end
