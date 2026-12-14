# typed: strict

module Importers
  module Presets
    # Vanguard's download center CSV (OfxDownload.csv). The file is two
    # tables: holdings first, one block per account,
    #
    #   Account Number,Investment Name,Symbol,Shares,Share Price,Total Value,
    #
    # then, after a few blank lines, the transactions this preset reads:
    #
    #   Account Number,Trade Date,Settlement Date,Transaction Type,Transaction Description,Investment Name,Symbol,Shares,Share Price,Principal Amount,Commissions and Fees,Net Amount,Accrued Interest,Account Type,
    #
    # (older files spell the fee column "Commission Fees"). Every row names
    # its account, so one file covers all of an owner's accounts. Dates are
    # MM/DD/YYYY; numbers plain; Shares negative on sells; Net Amount is the
    # cash effect after fees.
    #
    # "Sweep in" / "Sweep out" rows move cash in and out of the settlement
    # fund to pay for trades. They're Vanguard's plumbing, not activity, and
    # are skipped. An "Exchange" moves money between two mutual funds: a sell
    # of one and a buy of the other, by the sign of Shares.
    #
    # Sources: hledger's examples/csv/investment/vanguard.csv.rules;
    # beancount/beanbuff vanguard_csv.py; janikgar/wealthfolio_converter;
    # DJH961/Investment-Overview's action map. Confidence: medium-high for
    # this layout. Vanguard's newer XLSX-first "Transaction history" export
    # (Settlement Date,Trade Date,Symbol,…,Commission & fees**,Amount) is not
    # covered — confidence in its CSV form is too low to ship a mapping.
    class Vanguard < Preset
      K = Activity::Kind

      TYPES = T.let({
        "buy" => K::Buy, "sell" => K::Sell, "reinvestment" => K::Reinvest,
        "dividend" => K::Dividend, "capital gain (lt)" => K::CapitalGain, "capital gain (st)" => K::CapitalGain,
        "interest" => K::Interest, "return of capital" => K::ReturnOfCapital,
        "withholding" => K::TaxWithheld, "fee" => K::Fee,
        "stock split" => K::Split, "corp action (redemption)" => K::Sell,
        "sell to open" => K::Option, "buy to close" => K::Option, "buy to open" => K::Option, "sell to close" => K::Option
      }.freeze, T::Hash[String, Activity::Kind])

      # Shares in kind when the row has them, cash otherwise.
      MOVES = T.let([ "transfer (incoming)", "transfer (outgoing)", "rollover (incoming)", "rollover (outgoing)",
                      "conversion (incoming)", "conversion (outgoing)", "funds received", "funds received (adjustment)",
                      "funds withdrawn", "withdrawal", "contribution", "distribution" ].freeze, T::Array[String])

      SWEEPS = T.let([ "sweep in", "sweep out" ].freeze, T::Array[String])

      sig { override.returns(String) }
      def key = "vanguard"

      sig { override.returns(String) }
      def label = "Vanguard"

      sig { override.returns(String) }
      def broker_name = "Vanguard"

      sig { override.returns(T::Array[String]) }
      def signature = [ "Account Number", "Trade Date", "Settlement Date", "Transaction Type", "Net Amount" ]

      sig { override.params(cells: T::Array[String]).returns(T::Boolean) }
      def header?(cells)
        signature.all? { |name| cells.include?(name) }
      end

      sig { override.params(record: Preset::Record, preamble: T::Array[String]).returns(T.nilable(Activity)) }
      def activity(record, preamble)
        row = record.fields
        type = row["Transaction Type"].to_s.strip
        return nil if SWEEPS.include?(type.downcase)

        shares = money(row["Shares"])
        amount = money(row["Net Amount"])
        sym    = symbol(row["Symbol"])
        name   = text(row["Investment Name"])

        Activity.new(
          kind:            kind_for(type, shares, amount),
          trade_date:      date(row["Trade Date"]),
          settlement_date: optional_date(row["Settlement Date"]),
          action:          type,
          description:     [ text(row["Transaction Description"]), name ].compact.uniq.join(" · ").presence,
          symbol:          sym,
          security_type:   name.to_s.match?(/\bETF\b/i) ? "ETF" : nil,
          quantity:        size_of(shares),
          price:           size_of(money(row["Share Price"])),
          amount:          amount,
          fees:            size_of(money(row["Commissions and Fees"] || row["Commission Fees"])),
          account_number:  text(row["Account Number"])
        )
      end

      private

      sig do
        params(type: String, shares: T.nilable(BigDecimal), amount: T.nilable(BigDecimal)).returns(Activity::Kind)
      end
      def kind_for(type, shares, amount)
        name = type.downcase
        mapped = TYPES[name]
        return mapped if mapped

        qty  = shares || BigDecimal("0")
        cash = amount || BigDecimal("0")
        return (qty.negative? ? K::Sell : K::Buy) if name == "exchange" && qty.nonzero?
        if MOVES.include?(name)
          return (qty.negative? || name.include?("outgoing") ? K::TransferOut : K::TransferIn) if qty.nonzero?
          return cash.negative? ? K::CashOut : K::CashIn
        end

        K::Other
      end
    end
  end
end
