# typed: strict

module Importers
  module Presets
    # Fidelity account history: Activity & Orders › History › Download.
    #
    # The columns have moved more than once, so they're read by name, with
    # or without the " ($)" suffix:
    #
    #   Run Date,Action,Symbol,Security Description,Security Type,Quantity,Price ($),Commission ($),Fees ($),Accrued Interest ($),Amount ($),Settlement Date
    #   Run Date,Action,Symbol,Description,Type,Quantity,Price ($),Commission ($),Fees ($),Accrued Interest ($),Amount ($),Cash Balance ($),Settlement Date
    #   Run Date,Account,Account Number,Action,Symbol,Description,Type,Price ($),Quantity,Commission ($),Fees ($),Accrued Interest ($),Amount ($),Settlement Date
    #   Run Date,Account,Account Number,Action,Symbol,Description,Type,Exchange Quantity,Exchange Currency,Currency,Price,Quantity,Exchange Rate,Commission,Fees,Accrued Interest,Amount,Settlement Date
    #
    # The all-accounts download (Accounts_History.csv) names each row's
    # account; a single account's (History_for_Account_X12345678.csv) names
    # none, and imports into the account the dialog was opened on. The file
    # opens with up to a few blank or comma-only lines and closes with
    # disclaimer paragraphs and "Date downloaded …".
    #
    # Run Date is MM/DD/YYYY. Numbers are plain ("-3755.44"); Quantity is
    # negative on sells, Amount is the cash effect net of Commission and
    # Fees. Action is free text — "YOU BOUGHT VANGUARD … (VTI) (Cash)" — so
    # it is matched by its opening words.
    #
    # Core money market positions (SPAXX and friends) are Fidelity's cash:
    # trades and reinvestments in them are kept as Other, so they never
    # build a position out of the sweep; their dividends are still income.
    #
    # Sources: redstreet/beancount_reds_importers fidelity importers and
    # fixtures (incl. the Dec 2025 multi-currency layout); the Moneydance
    # "Fidelity stopped import" thread (Dec 2025 header); the F2O group's
    # Jan 2025 note on the Account / Account Number split. Confidence: high
    # for the columns, medium for the long tail of Action wordings.
    class Fidelity < Preset
      K = Activity::Kind

      CORE_SYMBOLS = T.let(%w[SPAXX FDRXX FZFXX SPRXX FCASH CORE].freeze, T::Array[String])

      # Opening words of Action, first match wins (longer phrases first
      # where one prefix contains another).
      PREFIXES = T.let([
        [ "YOU BOUGHT SHORT COVER", K::BuyToCover ],
        [ "YOU SOLD SHORT SALE", K::ShortSale ],
        [ "YOU BOUGHT", K::Buy ], [ "YOU SOLD", K::Sell ],
        # A cancelled trade reverses the one already imported.
        [ "BUY CANCEL", K::Sell ], [ "SELL CANCEL", K::Buy ],
        [ "REINVESTMENT", K::Reinvest ],
        [ "DIVIDEND RECEIVED", K::Dividend ], [ "DIVIDEND ADJUSTMENT", K::Dividend ],
        [ "SHORT-TERM CAP GAIN", K::CapitalGain ], [ "LONG-TERM CAP GAIN", K::CapitalGain ],
        [ "INTEREST EARNED", K::Interest ], [ "MUNI EXEMPT INT", K::Interest ], [ "INTEREST", K::Interest ],
        [ "RETURN OF CAPITAL", K::ReturnOfCapital ],
        [ "FOREIGN TAX PAID", K::TaxWithheld ], [ "ADJ FOREIGN TAX", K::TaxWithheld ],
        [ "NON-RESIDENT TAX", K::TaxWithheld ], [ "FED TAX WITHHELD", K::TaxWithheld ], [ "STATE TAX WITHHELD", K::TaxWithheld ],
        [ "FEE CHARGED", K::Fee ], [ "ADVISOR FEE", K::Fee ], [ "RECORDKEEPING FEE", K::Fee ], [ "LOAN MAINT", K::Fee ],
        [ "MARGIN INTEREST", K::Fee ],
        [ "ASSIGNED", K::Option ], [ "EXPIRED", K::Option ], [ "EXERCISED", K::Option ],
        [ "MERGER", K::CorporateAction ], [ "CONVERSION", K::CorporateAction ], [ "EXCHANGE", K::CorporateAction ],
        [ "CHANGE ON", K::CorporateAction ], [ "REDEMPTION PAYOUT", K::CorporateAction ], [ "SPIN", K::CorporateAction ],
        [ "REALIZED GAIN/LOSS", K::CorporateAction ], [ "REVERSE SPLIT", K::Split ]
      ].freeze, T::Array[[ String, Activity::Kind ]])

      # Shares in or out when the row has a quantity, cash otherwise.
      TRANSFERS = T.let([ "TRANSFERRED FROM", "TRANSFERRED TO", "TRANSFER OF ASSETS", "RECEIVED FROM",
                          "ROLLOVER SHARES", "JOURNALED", "DELIVERED" ].freeze, T::Array[String])
      CASH = T.let([ "DIRECT DEPOSIT", "DIRECT DEBIT", "ELECTRONIC FUNDS TRANSFER", "BILL PAYMENT", "DEBIT CARD",
                     "CHECK", "CASH ADVANCE", "WIRE TRANSFER", "CONTRIBUTION", "CASH CONTRIBUTION", "PARTIC CONTR",
                     "PART CONTRIB", "CO CONTR", "ROLLOVER CASH", "DIR ROLL", "NORMAL DISTR", "WITHDRAWAL",
                     "LOAN REPAYMENT", "IN LIEU OF FRX SHARE", "PURCHASE INTO CORE ACCOUNT",
                     "REDEMPTION FROM CORE ACCOUNT" ].freeze, T::Array[String])

      sig { override.returns(String) }
      def key = "fidelity"

      sig { override.returns(String) }
      def label = "Fidelity"

      sig { override.returns(String) }
      def broker_name = "Fidelity"

      sig { override.returns(T::Array[String]) }
      def signature = [ "Run Date", "Action", "Symbol", "Quantity", "Amount ($)" ]

      sig { override.params(cells: T::Array[String]).returns(T::Boolean) }
      def header?(cells)
        cells.include?("Run Date") && cells.include?("Action") && cells.include?("Symbol") &&
          (cells.include?("Amount ($)") || cells.include?("Amount"))
      end

      sig { override.params(record: Preset::Record, preamble: T::Array[String]).returns(T.nilable(Activity)) }
      def activity(record, preamble)
        row = record.fields
        action   = row["Action"].to_s.strip
        sym      = symbol(row["Symbol"])
        quantity = money(column(row, "Quantity"))
        amount   = money(column(row, "Amount"))
        fees     = [ unsigned(column(row, "Commission")), unsigned(column(row, "Fees")) ].compact.sum(BigDecimal("0"))
        option   = sym.to_s.start_with?("-") || action.match?(/OPENING TRANSACTION|CLOSING TRANSACTION/i)
        kind     = option ? K::Option : kind_for(action, quantity, amount)
        kind     = K::Other if CORE_SYMBOLS.include?(sym) && [ K::Buy, K::Sell, K::Reinvest ].include?(kind)

        Activity.new(
          kind:            kind,
          trade_date:      date(row["Run Date"]),
          settlement_date: optional_date(row["Settlement Date"]),
          action:          action,
          description:     action.presence || text(row["Description"] || row["Security Description"]),
          symbol:          option || cusip?(sym) ? nil : sym,
          cusip:           cusip?(sym) ? sym : nil,
          security_type:   text(row["Security Type"]),
          quantity:        size_of(quantity),
          price:           unsigned(column(row, "Price")),
          amount:          amount,
          fees:            size_of(fees),
          account_number:  account_number(row),
          account_name:    text(row["Account"]),
          currency:        text(row["Currency"])
        )
      end

      private

      sig { params(row: T::Hash[T.untyped, T.untyped], name: String).returns(T.nilable(String)) }
      def column(row, name)
        row["#{name} ($)"] || row[name]
      end

      sig do
        params(action: String, quantity: T.nilable(BigDecimal), amount: T.nilable(BigDecimal)).returns(Activity::Kind)
      end
      def kind_for(action, quantity, amount)
        upper = action.upcase
        found = PREFIXES.find { |prefix, _| upper.start_with?(prefix) }
        return found.last if found

        qty = quantity || BigDecimal("0")
        cash = amount || BigDecimal("0")
        # A split arrives as "DISTRIBUTION" of shares with no cash.
        return K::Split if upper.start_with?("DISTRIBUTION") && qty.nonzero? && cash.zero?
        return (qty.negative? ? K::TransferOut : K::TransferIn) if TRANSFERS.any? { |p| upper.start_with?(p) } && qty.nonzero?
        return (cash.negative? ? K::CashOut : K::CashIn) if (TRANSFERS + CASH + [ "DISTRIBUTION" ]).any? { |p| upper.start_with?(p) }

        K::Other
      end

      # The newer all-accounts layout has "Account Number"; the older one a
      # single "Account" cell like "Individual X12345678".
      sig { params(row: T::Hash[T.untyped, T.untyped]).returns(T.nilable(String)) }
      def account_number(row)
        text(row["Account Number"]) || row["Account"].to_s[/[A-Z]?\d{5,}/]
      end
    end
  end
end
