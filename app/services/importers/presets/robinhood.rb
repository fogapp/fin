# typed: strict

module Importers
  module Presets
    # Robinhood's account activity report (Account › Reports and statements
    # › Reports › Generate, CSV):
    #
    #   "Activity Date","Process Date","Settle Date","Instrument","Description","Trans Code","Quantity","Price","Amount"
    #
    # No preamble; the file ends with a lone "" line and a disclaimer row.
    # The report names no account, so it imports into the account the
    # dialog was opened on. Dates are M/D/YYYY, unpadded. Money is
    # "$6,000.00", negatives in parentheses "($201.91)". Quantity is
    # unsigned (an "S" suffix marks a short leg); Trans Code says the side.
    # There's no fee column — regulatory fees are inside Amount. Description
    # often spans two lines: "Amazon\nCUSIP: 023135106".
    #
    # Crypto and Robinhood Spending are not in this report.
    #
    # Sources: uzairansaruzi/robinhood-tracker (data reference and a real
    # export), zandy700/statement2csv, ankthba/meridian robinhood.rs,
    # medloh/stockpile. Confidence: high for the columns and the common
    # codes, medium for the rare ones (OCA, CFIR, XENT_*, MRGR).
    class Robinhood < Preset
      K = Activity::Kind

      HEADERS = T.let([ "Activity Date", "Process Date", "Settle Date", "Instrument", "Description", "Trans Code",
                        "Quantity", "Price", "Amount" ].freeze, T::Array[String])

      CODES = T.let({
        "BUY" => K::Buy, "SELL" => K::Sell,
        # A cancelled trade reverses the one already imported.
        "BCXL" => K::Sell, "SCXL" => K::Buy,
        "CDIV" => K::Dividend, "MDIV" => K::Dividend, "SCAP" => K::CapitalGain,
        "INT" => K::Interest, "SLIP" => K::Interest,
        "MINT" => K::Fee, "GOLD" => K::Fee, "AFEE" => K::Fee, "DFEE" => K::Fee, "MFEE" => K::Fee,
        "DTAX" => K::TaxWithheld,
        "SPL" => K::Split, "SPR" => K::Split,
        "SXCH" => K::CorporateAction, "SOFF" => K::CorporateAction, "MRGS" => K::CorporateAction,
        "MRGC" => K::CorporateAction, "MRGR" => K::CorporateAction, "CONV" => K::CorporateAction,
        "BTO" => K::Option, "STC" => K::Option, "STO" => K::Option, "BTC" => K::Option, "OEXP" => K::Option,
        "OASGN" => K::Option, "OEXCS" => K::Option, "OCA" => K::Option, "OCC" => K::Option,
        "REC" => K::TransferIn, "ACATI" => K::TransferIn, "ACATO" => K::TransferOut
      }.freeze, T::Hash[String, Activity::Kind])

      # Cash in or out, by the sign of Amount.
      CASH = T.let(%w[ACH RTP WIRE DCF ITRF JNLC CFIR FUTSWP MTCH GDBP GMPC MISC CIL ACATS XENT XENT_CC XENT_RWR
                      XENT_RWM].freeze, T::Array[String])

      sig { override.returns(String) }
      def key = "robinhood"

      sig { override.returns(String) }
      def label = "Robinhood"

      sig { override.returns(String) }
      def broker_name = "Robinhood"

      sig { override.returns(T::Array[String]) }
      def signature = HEADERS

      sig { override.params(cells: T::Array[String]).returns(T::Boolean) }
      def header?(cells)
        HEADERS.all? { |name| cells.include?(name) }
      end

      sig { override.params(record: Preset::Record, preamble: T::Array[String]).returns(T.nilable(Activity)) }
      def activity(record, preamble)
        row = record.fields
        code   = row["Trans Code"].to_s.strip
        amount = money(row["Amount"])
        lines  = row["Description"].to_s.split(/\r?\n/).map(&:strip)
        # "12.5S" — the S marks a short leg; the number is the quantity.
        quantity = money(row["Quantity"].to_s.sub(/S\z/i, ""))
        kind     = kind_for(code, amount, lines.join(" "))

        Activity.new(
          kind:            kind,
          trade_date:      date(row["Activity Date"]),
          settlement_date: optional_date(row["Settle Date"]),
          action:          code,
          description:     lines.reject { |l| l.start_with?("CUSIP:") }.join(" ").presence,
          # An option row's Instrument is the underlying, not what traded.
          symbol:          kind == K::Option ? nil : symbol(row["Instrument"]),
          cusip:           lines.join(" ")[/CUSIP:\s*(\w{9})/, 1],
          quantity:        size_of(quantity),
          price:           unsigned(row["Price"]),
          amount:          amount
        )
      end

      private

      sig { params(code: String, amount: T.nilable(BigDecimal), description: String).returns(Activity::Kind) }
      def kind_for(code, amount, description)
        upper = code.upcase
        # A dividend reinvestment is a Buy whose description says so.
        return K::Reinvest if upper == "BUY" && description.match?(/reinvest/i)

        mapped = CODES[upper]
        return mapped if mapped

        cash = amount || BigDecimal("0")
        if upper == "JNLS"
          return cash.negative? || description.match?(/\b(out|to)\b/i) ? K::TransferOut : K::TransferIn
        end
        return (cash.negative? ? K::CashOut : K::CashIn) if CASH.include?(upper)

        K::Other
      end
    end
  end
end
