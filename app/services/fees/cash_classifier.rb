# typed: strict

module Fees
  # Decides whether a bank or card transaction is a fee, and which kind.
  #
  # Three signals, strongest first:
  #   1. Plaid's detailed category (BANK_FEES_*), on synced rows.
  #   2. The statement wording, which is what CSV-imported rows have. Only
  #      phrases banks actually print are matched — never a bare "fee", which
  #      would sweep in parking, tolls and registration charges paid to a
  #      merchant.
  #   3. A household category whose name says fee, so anything the patterns
  #      miss can be filed by hand (or by a workflow) and still show up.
  #
  # A credit (positive amount) only counts when it reads as a fee coming
  # back — a reversal, refund or waiver — so interest earned and ordinary
  # refunds never net against fees.
  module CashClassifier
    extend T::Sig

    Match = Struct.new(:kind, :refund, keyword_init: true)

    PLAID_KINDS = T.let({
      "BANK_FEES_ATM_FEES"                 => Kind::Atm,
      "BANK_FEES_FOREIGN_TRANSACTION_FEES" => Kind::ForeignTransaction,
      "BANK_FEES_INSUFFICIENT_FUNDS"       => Kind::InsufficientFunds,
      "BANK_FEES_INTEREST_CHARGE"          => Kind::Interest,
      "BANK_FEES_OVERDRAFT_FEES"           => Kind::Overdraft
    }.freeze, T::Hash[String, Kind])

    # Ordered: the first match wins, so the specific phrasings come before
    # the general ones ("late fee" before "service fee").
    PATTERNS = T.let([
      [ /\boverdraft\b|\bOD (?:fee|charge)\b|\bOD item\b/i,                                         Kind::Overdraft ],
      [ /\binsufficient funds\b|\bNSF\b|\breturned item\b/i,                                       Kind::InsufficientFunds ],
      [ /\bforeign (?:transaction|trans\.?|exchange|currency)\b.*\b(?:fee|charge)|\b(?:intl|international) (?:transaction|txn|service|purchase) (?:fee|charge)|\bFX fee\b/i,
        Kind::ForeignTransaction ],
      [ /\bATM\b.*\b(?:fee|surcharge|charge)\b|\bnon-?(?:network|bank) (?:ATM|withdrawal)\b/i,       Kind::Atm ],
      [ /\blate (?:payment )?(?:fee|charge)\b/i,                                                   Kind::Late ],
      [ /\bcash advance (?:fee|charge)\b|\bbalance transfer (?:fee|charge)\b/i,                    Kind::CashAdvance ],
      [ /\binterest charge|\bpurchase interest\b|\bcash advance interest\b|\bfinance charge\b|\binterest charged\b/i,
        Kind::Interest ],
      [ /\bannual (?:membership )?fee\b/i,                                                         Kind::Annual ],
      [ /\bwire (?:transfer )?fee\b|\b(?:incoming|outgoing|domestic|international) wire (?:fee|charge)\b/i,
        Kind::Wire ],
      [ /\b(?:monthly )?(?:maintenance|service) (?:fee|charge)\b|\bpaper statement fee\b|\baccount fee\b/i,
        Kind::Maintenance ]
    ].freeze, T::Array[[ Regexp, Kind ]])

    REFUND = T.let(
      /\b(?:fee|charge|interest)\b.*\b(?:reversal|reversed|refund(?:ed)?|waived?|rebate|credit)\b|\b(?:reversal|refund|waiver|rebate) of\b|\bcourtesy (?:credit|refund)\b/i,
      Regexp
    )

    FEE_CATEGORY = T.let(/\bfees?\b|\bbank charges?\b/i, Regexp)

    # Cheap SQL prefilter (a Postgres case-insensitive regex) for the
    # candidates #classify then decides on. It only has to be a superset of
    # what the patterns can match.
    PREFILTER_PATTERN = T.let(
      %w[fee charge overdraft insufficient nsf returned interest surcharge waive revers refund rebate].join("|").freeze,
      String
    )

    sig do
      params(amount: T.untyped, description: T.nilable(String), memo: T.nilable(String),
             raw_category: T.nilable(String), category_name: T.nilable(String)).returns(T.nilable(Match))
    end
    def self.classify(amount:, description:, memo: nil, raw_category: nil, category_name: nil)
      amount = amount.to_d
      return nil if amount.zero?

      text = [ description, memo ].compact.join(" ")
      plaid_fee = raw_category.to_s.start_with?("BANK_FEES")
      kind = kind_for(text, raw_category, plaid_fee, category_name)
      return nil if kind.nil?

      if amount.positive?
        # Money in: a fee only when it reads as one coming back.
        return nil unless REFUND.match?(text) || plaid_fee

        Match.new(kind: kind, refund: true)
      else
        Match.new(kind: kind, refund: false)
      end
    end

    sig do
      params(text: String, raw_category: T.nilable(String), plaid_fee: T::Boolean,
             category_name: T.nilable(String)).returns(T.nilable(Kind))
    end
    def self.kind_for(text, raw_category, plaid_fee, category_name)
      if plaid_fee
        # Plaid's "other bank fees" bucket is refined by the wording when it can be.
        return PLAID_KINDS[raw_category.to_s] || pattern_kind(text) || Kind::OtherBank
      end

      pattern_kind(text) || (FEE_CATEGORY.match?(category_name.to_s) ? Kind::OtherBank : nil)
    end
    private_class_method :kind_for

    sig { params(text: String).returns(T.nilable(Kind)) }
    def self.pattern_kind(text)
      PATTERNS.each { |pattern, kind| return kind if pattern.match?(text) }
      nil
    end
  end
end
