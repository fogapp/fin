# typed: strict

module Importers
  module Presets
    # One row of a broker's transaction history, read into Fin's terms. Each
    # preset turns its broker's columns and action codes into these; the
    # importer (BrokerExportCsv) and the preview take it from there, so every
    # broker lands on the same transaction types.
    class Activity < T::Struct
      # What happened, decided by the preset from the broker's action code.
      # Each kind lands on one Fin transaction type (TYPES). The kinds Fin
      # can't yet model (options, short sales, corporate actions, return of
      # capital) get their own non-position categories: the row is kept and
      # visible, but it never moves a position or its cost basis — booked as
      # a buy or sell it would corrupt the long position beside it. See
      # docs/investment-activity-audit.md.
      class Kind < T::Enum
        enums do
          Buy             = new("buy")
          Sell            = new("sell")
          # Shares bought with a distribution. The distribution itself is
          # its own Dividend / CapitalGain / Interest row.
          Reinvest        = new("reinvest")
          Dividend        = new("dividend")
          # A fund's capital gain distribution: income, not a sale.
          CapitalGain     = new("capital_gain")
          Interest        = new("interest")
          ReturnOfCapital = new("return_of_capital")
          # A fee charged (cash out) or refunded (cash in, stored negative).
          Fee             = new("fee")
          # Tax withheld (cash out) or refunded (cash in, stored negative).
          TaxWithheld     = new("tax_withheld")
          # Securities moving in or out in kind.
          TransferIn      = new("transfer_in")
          TransferOut     = new("transfer_out")
          # Cash moving in or out (deposits, withdrawals, journals).
          CashIn          = new("cash_in")
          CashOut         = new("cash_out")
          # Recorded only: quantities follow the split from market data
          # (Positions::SplitAdjustment), so a split row moving shares would
          # count it twice.
          Split           = new("split")
          CorporateAction = new("corporate_action")
          Option          = new("option")
          ShortSale       = new("short_sale")
          BuyToCover      = new("buy_to_cover")
          Other           = new("other")
        end
      end

      Type = Struct.new(:code, :category, :description, keyword_init: true)

      TYPES = T.let({
        Kind::Buy             => Type.new(code: "BUY",      category: TransactionType::Category::PURCHASE,     description: "Bought"),
        Kind::Sell            => Type.new(code: "SELL",     category: TransactionType::Category::SALE,         description: "Sold"),
        Kind::Reinvest        => Type.new(code: "REINVEST", category: TransactionType::Category::PURCHASE,     description: "Reinvestment"),
        Kind::Dividend        => Type.new(code: "DIV",      category: TransactionType::Category::DIVIDEND,     description: "Dividend"),
        Kind::CapitalGain     => Type.new(code: "CGDIST",   category: TransactionType::Category::DIVIDEND,     description: "Capital gain distribution"),
        Kind::Interest        => Type.new(code: "INT",      category: TransactionType::Category::INTEREST,     description: "Interest"),
        Kind::ReturnOfCapital => Type.new(code: "ROC",      category: "Return of Capital",                     description: "Return of capital"),
        Kind::Fee             => Type.new(code: "FEE",      category: TransactionType::Category::FEES,         description: "Fee"),
        Kind::TaxWithheld     => Type.new(code: "TAX",      category: "Tax Withheld",                          description: "Tax withheld"),
        Kind::TransferIn      => Type.new(code: "SEC-IN",   category: TransactionType::Category::TRANSFER_IN,  description: "Securities transferred in"),
        Kind::TransferOut     => Type.new(code: "SEC-OUT",  category: TransactionType::Category::TRANSFER_OUT, description: "Securities transferred out"),
        Kind::CashIn          => Type.new(code: "CASH-IN",  category: "Deposit",                               description: "Cash in"),
        Kind::CashOut         => Type.new(code: "CASH-OUT", category: "Withdrawal",                            description: "Cash out"),
        Kind::Split           => Type.new(code: "SPLIT",    category: "Stock Split",                           description: "Stock split"),
        Kind::CorporateAction => Type.new(code: "CORP-ACT", category: "Corporate Action",                      description: "Corporate action"),
        Kind::Option          => Type.new(code: "OPTION",   category: "Option",                                description: "Option activity"),
        Kind::ShortSale       => Type.new(code: "SHORT",    category: "Short Sale",                            description: "Sold short"),
        Kind::BuyToCover      => Type.new(code: "COVER",    category: "Buy to Cover",                          description: "Bought to cover"),
        Kind::Other           => Type.new(code: "OTHER",    category: "Other",                                 description: "Other")
      }.freeze, T::Hash[Kind, Type])

      # Kinds whose quantity is a share count worth keeping.
      SHARE_KINDS = T.let(
        [ Kind::Buy, Kind::Sell, Kind::Reinvest, Kind::TransferIn, Kind::TransferOut, Kind::Split,
          Kind::CorporateAction, Kind::ShortSale, Kind::BuyToCover, Kind::Option ].freeze,
        T::Array[Kind]
      )
      ACQUISITIONS = T.let([ Kind::Buy, Kind::Reinvest ].freeze, T::Array[Kind])
      INCOME       = T.let([ Kind::Dividend, Kind::CapitalGain, Kind::Interest ].freeze, T::Array[Kind])
      # Kinds whose cash effect is a charge: stored positive, a refund negative.
      CHARGES      = T.let([ Kind::Fee, Kind::TaxWithheld ].freeze, T::Array[Kind])

      const :kind, Kind
      const :trade_date, Date
      const :settlement_date, T.nilable(Date), default: nil
      # The broker's own action text, e.g. "Reinvest Shares" or "CDIV".
      const :action, String
      const :description, T.nilable(String), default: nil
      const :symbol, T.nilable(String), default: nil
      const :cusip, T.nilable(String), default: nil
      const :isin, T.nilable(String), default: nil
      # Free-form ("ETF", "Mutual Fund"), for Instruments::Resolver.
      const :security_type, T.nilable(String), default: nil
      # Unsigned share count.
      const :quantity, T.nilable(BigDecimal), default: nil
      const :price, T.nilable(BigDecimal), default: nil
      # The cash effect on the account as the broker signs it: negative for
      # money out (a buy, a fee), positive for money in. For a transfer in
      # kind, its market value when the broker states one.
      const :amount, T.nilable(BigDecimal), default: nil
      # The cost basis a disposal gives up, when the broker reports it
      # (Interactive Brokers' Basis). Unsigned.
      const :basis, T.nilable(BigDecimal), default: nil
      # Commissions and fees on the trade, unsigned.
      const :fees, T.nilable(BigDecimal), default: nil
      const :account_number, T.nilable(String), default: nil
      const :account_name, T.nilable(String), default: nil
      const :currency, T.nilable(String), default: nil

      sig { returns(Type) }
      def type
        TYPES.fetch(kind)
      end

      # What the activity cost, for an acquisition: the cash it took, else
      # quantity × price plus fees.
      sig { returns(T.nilable(BigDecimal)) }
      def acquisition_cost
        return nil unless ACQUISITIONS.include?(kind) || kind == Kind::BuyToCover

        cash = amount
        return cash.abs if cash&.nonzero?

        qty = quantity
        px  = price
        return nil if qty.nil? || px.nil?

        (qty * px) + (fees || BigDecimal("0"))
      end
    end
  end
end
