# typed: strict

module Importers
  module Presets
    # Charles Schwab brokerage history: Accounts › History › Export (CSV).
    #
    #   "Date","Action","Symbol","Description","Quantity","Price","Fees & Comm","Amount"
    #
    # Two layouts share that header. The older one opens with a title line,
    # `"Transactions  for account XXXX-1234 as of 09/27/2022 02:03:53 AM ET"`,
    # ends the header with a trailing comma and closes with a
    # `"Transactions Total"` row. The current one (since the TD Ameritrade
    # migration, 2023) is the header and the rows alone, the account only in
    # the file name — so it imports into the account the dialog was opened on.
    #
    # Dates are MM/DD/YYYY, or "04/17/2026 as of 04/15/2026" (posted, then
    # effective — the first is taken). Money is "$1,234.56" / "-$3,320.05",
    # Amount signed as the cash effect and already net of "Fees & Comm".
    # Quantity is unsigned on buys and sells; the Action says the side.
    # Options carry a symbol like "SPY 03/28/2026 480.00 P".
    #
    # Sources: jbms/beancount-import schwab_csv.py (action enum) and its PR
    # #235 (the title-less layout); redstreet/beancount_reds_importers
    # schwab_csv_brokerage and its fixture; rlan/convert-csv-schwab2pp.
    # Confidence: high for the columns and both layouts, medium for the rarer
    # actions (Spin-off, Name Change, Return Of Capital are from memory).
    class Schwab < Preset
      HEADERS = T.let(%w[Date Action Symbol Description Quantity Price Fees\ &\ Comm Amount].freeze, T::Array[String])

      K = Activity::Kind

      ACTIONS = T.let({
        "buy" => K::Buy, "sell" => K::Sell,
        "reinvest shares" => K::Reinvest,
        "short term cap gain reinvest" => K::CapitalGain, "long term cap gain reinvest" => K::CapitalGain,
        "reinvest dividend" => K::Dividend, "qualified dividend" => K::Dividend, "non-qualified div" => K::Dividend,
        "cash dividend" => K::Dividend, "special dividend" => K::Dividend, "special qual div" => K::Dividend,
        "qual div reinvest" => K::Dividend, "pr yr cash div" => K::Dividend, "pr yr div reinvest" => K::Dividend,
        "pr yr special div" => K::Dividend, "div adjustment" => K::Dividend, "reinvestment adj" => K::Dividend,
        "short term cap gain" => K::CapitalGain, "long term cap gain" => K::CapitalGain,
        "bank interest" => K::Interest, "credit interest" => K::Interest, "bond interest" => K::Interest,
        "margin interest" => K::Fee,
        "return of capital" => K::ReturnOfCapital,
        "nra tax adj" => K::TaxWithheld, "nra withholding" => K::TaxWithheld, "foreign tax paid" => K::TaxWithheld,
        "adr mgmt fee" => K::Fee, "service fee" => K::Fee, "advisor fee" => K::Fee,
        "stock split" => K::Split, "reverse split" => K::Split,
        "stock merger" => K::CorporateAction, "spin-off" => K::CorporateAction, "name change" => K::CorporateAction,
        "reorganized issue" => K::CorporateAction, "full redemption adj" => K::CorporateAction,
        "exchange or exercise" => K::Option, "assigned" => K::Option, "expired" => K::Option,
        "buy to open" => K::Option, "buy to close" => K::Option, "sell to open" => K::Option, "sell to close" => K::Option,
        "sell short" => K::ShortSale, "buy to cover" => K::BuyToCover
      }.freeze, T::Hash[String, Activity::Kind])

      # Shares moving between accounts in kind; signed by Quantity.
      SHARE_TRANSFERS = T.let([ "journaled shares", "security transfer", "internal transfer", "stock plan activity",
                                "promotional award" ].freeze, T::Array[String])
      # Cash moving in or out; signed by Amount.
      CASH_MOVES = T.let([ "journal", "moneylink transfer", "moneylink deposit", "bank transfer", "wire sent",
                           "wire received", "wire funds", "wire funds received", "funds received", "funds paid",
                           "atm withdrawal", "schwab atm rebate", "misc cash entry", "misc credits", "cash in lieu",
                           "futures mm sweep" ].freeze, T::Array[String])

      sig { override.returns(String) }
      def key = "schwab"

      sig { override.returns(String) }
      def label = "Schwab"

      sig { override.returns(String) }
      def broker_name = "Charles Schwab"

      sig { override.returns(T::Array[String]) }
      def signature = HEADERS

      sig { override.params(cells: T::Array[String]).returns(T::Boolean) }
      def header?(cells)
        cells.reject(&:empty?) == HEADERS
      end

      sig { override.params(record: Preset::Record, preamble: T::Array[String]).returns(T.nilable(Activity)) }
      def activity(record, preamble)
        row = record.fields
        return nil if row["Date"].to_s.start_with?("Transactions Total")

        action = row["Action"].to_s.strip
        amount = money(row["Amount"])
        raw_quantity = money(row["Quantity"])
        sym = symbol(row["Symbol"])

        Activity.new(
          kind:            kind_for(action, raw_quantity, amount),
          trade_date:      date(row["Date"]),
          action:          action,
          description:     text(row["Description"]),
          # An option's symbol names a contract, not an instrument.
          symbol:          sym&.include?(" ") ? nil : sym,
          cusip:           cusip?(sym) ? sym : nil,
          quantity:        raw_quantity&.abs,
          price:           unsigned(row["Price"]),
          amount:          amount,
          fees:            unsigned(row["Fees & Comm"]),
          account_number:  account_number(preamble)
        )
      end

      private

      sig do
        params(action: String, quantity: T.nilable(BigDecimal), amount: T.nilable(BigDecimal)).returns(Activity::Kind)
      end
      def kind_for(action, quantity, amount)
        name = action.downcase
        mapped = ACTIONS[name]
        return mapped if mapped
        return ((quantity || 0).negative? ? K::TransferOut : K::TransferIn) if SHARE_TRANSFERS.include?(name)
        return ((amount || 0).negative? ? K::CashOut : K::CashIn) if CASH_MOVES.include?(name)

        K::Other
      end

      # "Transactions  for account XXXX-1234 as of …" or "… for account
      # General Investing ...234 as of …" — the older layout's title line.
      sig { params(preamble: T::Array[String]).returns(T.nilable(String)) }
      def account_number(preamble)
        title = preamble.find { |line| line.include?("for account") }
        return nil if title.nil?

        title[/for account\s+(.+?)\s+as of/i, 1]&.then { |name| name[/[X.\d-]*\d{3,}\z/] || name }&.strip.presence
      end
    end
  end
end
