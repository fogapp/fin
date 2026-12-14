# typed: strict

module Fees
  # What a fee is, for the Fees page: its label, the group it rolls up into,
  # whether a household can usually avoid it, and a one-line hint saying how.
  # The page's point is surfacing charges that hide inside a statement, so
  # the hint matters as much as the total.
  class Kind < T::Enum
    extend T::Sig

    enums do
      Overdraft          = new("overdraft")
      InsufficientFunds  = new("insufficient_funds")
      Atm                = new("atm")
      ForeignTransaction = new("foreign_transaction")
      Late               = new("late")
      Interest           = new("interest")
      Maintenance        = new("maintenance")
      CashAdvance        = new("cash_advance")
      Annual             = new("annual")
      Wire               = new("wire")
      OtherBank          = new("other_bank")
      Advisory           = new("advisory")
      Commission         = new("commission")
      Network            = new("network")
    end

    # The page's three roll-ups: what the bank and cards charge, interest on
    # carried balances, and the cost of investing.
    module Group
      BANKING   = "banking"
      INTEREST  = "interest"
      INVESTING = "investing"

      ALL = T.let([ BANKING, INTEREST, INVESTING ].freeze, T::Array[String])
    end

    Meta = Struct.new(:label, :group, :avoidable, :hint, keyword_init: true)

    META = T.let({
      Overdraft          => Meta.new(label: "Overdraft fees", group: Group::BANKING, avoidable: true,
                                     hint: "Overdraft protection from a linked savings account, or a low-balance alert, usually prevents these."),
      InsufficientFunds  => Meta.new(label: "Insufficient funds", group: Group::BANKING, avoidable: true,
                                     hint: "Returned-item fees. A low-balance alert catches them before a payment bounces."),
      Atm                => Meta.new(label: "ATM fees", group: Group::BANKING, avoidable: true,
                                     hint: "Out-of-network ATM charges. Many accounts refund these on request."),
      ForeignTransaction => Meta.new(label: "Foreign transaction fees", group: Group::BANKING, avoidable: true,
                                     hint: "Usually about 3% of each purchase abroad. A card with no foreign transaction fee avoids them."),
      Late               => Meta.new(label: "Late fees", group: Group::BANKING, avoidable: true,
                                     hint: "Autopay for at least the minimum payment prevents these. Issuers often waive a first one if asked."),
      Interest           => Meta.new(label: "Interest charged", group: Group::INTEREST, avoidable: true,
                                     hint: "Interest on a carried card balance. Paying the statement balance in full stops it."),
      Maintenance        => Meta.new(label: "Account service fees", group: Group::BANKING, avoidable: true,
                                     hint: "Monthly service fees are often waived with a minimum balance or a direct deposit."),
      CashAdvance        => Meta.new(label: "Cash advance and balance transfer fees", group: Group::BANKING, avoidable: true,
                                     hint: "Charged up front, before any interest. A debit withdrawal costs nothing."),
      Annual             => Meta.new(label: "Annual card fees", group: Group::BANKING, avoidable: false,
                                     hint: "A choice rather than a penalty. Worth checking against the rewards the card earned."),
      Wire               => Meta.new(label: "Wire fees", group: Group::BANKING, avoidable: false,
                                     hint: nil),
      OtherBank          => Meta.new(label: "Other bank fees", group: Group::BANKING, avoidable: false,
                                     hint: nil),
      Advisory           => Meta.new(label: "Advisory and account fees", group: Group::INVESTING, avoidable: false,
                                     hint: "Charged inside the brokerage account, so they never show on a bank statement."),
      Commission         => Meta.new(label: "Trading commissions", group: Group::INVESTING, avoidable: false,
                                     hint: nil),
      Network            => Meta.new(label: "Network fees", group: Group::INVESTING, avoidable: false,
                                     hint: "Gas paid on crypto transfers, booked when the wallet's balance is reconciled.")
    }.freeze, T::Hash[Kind, Meta])

    sig { returns(Meta) }
    def meta
      META.fetch(self)
    end

    sig { returns(String) }
    def label = meta.label

    sig { returns(String) }
    def group = meta.group

    sig { returns(T::Boolean) }
    def avoidable? = meta.avoidable

    sig { returns(T.nilable(String)) }
    def hint = meta.hint
  end
end
