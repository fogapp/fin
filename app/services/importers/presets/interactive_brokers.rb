# typed: strict

module Importers
  module Presets
    # Interactive Brokers' Activity Statement in CSV (Performance & Reports ›
    # Statements › Activity › Download CSV) — the export every account can
    # pull without setting anything up. It isn't one table: every line is
    #
    #   <Section>,<Header|Data|SubTotal|Total|Notes>,<fields…>
    #
    # and each section declares its own columns in a Header line (more than
    # once when its asset categories differ). This preset reads:
    #
    #   Account Information,Data,Account,U1234567
    #   Trades,Header,DataDiscriminator,Asset Category,Currency,Symbol,Date/Time,Quantity,T. Price,C. Price,Proceeds,Comm/Fee,Basis,Realized P/L,MTM P/L,Code
    #   Dividends,Header,Currency,Date,Description,Amount
    #   Withholding Tax,Header,Currency,Date,Description,Amount,Code
    #   Deposits & Withdrawals,Header,Currency,Settle Date,Description,Amount
    #   Fees,Header,Subtitle,Currency,Date,Description,Amount
    #   Interest,Header,Currency,Date,Description,Amount
    #   Corporate Actions,Header,Asset Category,Currency,Report Date,Date/Time,Description,Quantity,Proceeds,Value,Realized P/L,Code
    #   Transfers,Header,Asset Category,Currency,Symbol,Date,Type,Direction,Xfer Company,Xfer Account,Qty,Xfer Price,Market Value,Realized P/L,Cash Amount,Code
    #
    # Trades are taken at the Order (or, in custom statements, Trade) level,
    # skipping ClosedLot detail and totals. Quantity is signed (negative
    # sells), Proceeds negative on buys, Comm/Fee negative, and Basis is the
    # cost a sale gives up — kept as the disposal's cost. Dates are
    # "2026-01-15, 11:20:05" or 2026-01-15. Dividend and tax descriptions
    # lead with "AAPL(US0378331005)": the symbol and ISIN.
    #
    # Amounts are in each row's currency. Rows in a currency other than USD
    # import with their local amounts only (see BrokerExportCsv); Forex
    # conversion trades are not securities and are skipped.
    #
    # Flex Query CSVs are user-configured (columns and date formats vary per
    # query) and aren't covered.
    #
    # Sources: oittaa/ibkr-report-parser (fixtures and section definitions),
    # manojVivek/itr-schedule-fa-from-ibkr and G061206/ibkrstatement sample
    # statements, csingley/ibflex enums. Confidence: high for the section
    # layout and the Trades / Dividends / Withholding Tax / Deposits /
    # Interest / Fees columns; medium for Corporate Actions and Transfers,
    # whose columns vary more between statement versions.
    class InteractiveBrokers < Preset
      K = Activity::Kind

      SECTIONS = T.let([ "Trades", "Dividends", "Withholding Tax", "Deposits & Withdrawals", "Fees", "Interest",
                         "Corporate Actions", "Transfers" ].freeze, T::Array[String])
      DATE_FORMATS = T.let(%w[%Y-%m-%d %Y%m%d %m/%d/%Y].freeze, T::Array[String])
      # "AAPL(US0378331005) Cash Dividend USD 0.26 per Share"
      SECURITY = /\A\s*([^\s(]+)\s*\(([A-Z]{2}[A-Z0-9]{9}\d)\)/

      sig { override.returns(String) }
      def key = "interactive_brokers"

      sig { override.returns(String) }
      def label = "Interactive Brokers"

      sig { override.returns(String) }
      def broker_name = "Interactive Brokers"

      sig { override.returns(T::Array[String]) }
      def signature = [ "Statement,Header,Field Name,Field Value", "Trades,Header,DataDiscriminator,…" ]

      # The statement's first line, or any section header line — a custom
      # statement can leave the Statement section out.
      sig { override.params(cells: T::Array[String]).returns(T::Boolean) }
      def header?(cells)
        return false unless cells[1] == "Header"

        (cells[0] == "Statement" && cells[2] == "Field Name") ||
          (cells[0] == "Trades" && cells[2] == "DataDiscriminator")
      end

      sig { override.params(lines: T::Array[String]).returns(T::Array[Preset::Record]) }
      def records(lines)
        return [] if header_line(lines).nil?

        columns = T.let({}, T::Hash[String, T::Array[String]])
        account = T.let(nil, T.nilable(String))
        out = T.let([], T::Array[Preset::Record])
        lines.each_with_index do |line, index|
          cells = Presets.cells(line)
          section, kind = cells[0], cells[1]
          next if section.nil? || kind.nil?

          if section == "Account Information" && kind == "Data" && cells[2] == "Account"
            account = cells[3].presence
          elsif kind == "Header"
            columns[section] = cells.drop(2)
          elsif kind == "Data" && SECTIONS.include?(section) && columns.key?(section)
            fields = T.must(columns[section]).zip(cells.drop(2)).to_h
            fields["Section"] = section
            fields["Account"] ||= account
            out << Preset::Record.new(line: index + 1, fields: fields)
          end
        end
        out
      end

      sig { override.params(lines: T::Array[String]).returns(T::Array[String]) }
      def preamble(lines) = []

      sig { override.params(record: Preset::Record, preamble: T::Array[String]).returns(T.nilable(Activity)) }
      def activity(record, preamble)
        row = record.fields
        currency = text(row["Currency"])
        # Totals lines: "Total", "Total in USD", "Total Dividends in USD".
        return nil if currency.nil? || currency.start_with?("Total")

        case row["Section"]
        when "Trades"                 then trade(row)
        when "Dividends"              then cash_event(row, K::Dividend)
        when "Withholding Tax"        then cash_event(row, K::TaxWithheld)
        when "Fees"                   then cash_event(row, K::Fee)
        when "Interest"               then cash_event(row, (money(row["Amount"]) || 0).negative? ? K::Fee : K::Interest)
        when "Deposits & Withdrawals" then cash_event(row, (money(row["Amount"]) || 0).negative? ? K::CashOut : K::CashIn)
        when "Corporate Actions"      then corporate_action(row)
        when "Transfers"              then transfer(row)
        end
      end

      private

      sig { params(row: T::Hash[T.untyped, T.untyped]).returns(T.nilable(Activity)) }
      def trade(row)
        return nil unless %w[Order Trade].include?(row["DataDiscriminator"])

        category = row["Asset Category"].to_s
        return nil if category == "Forex"

        codes    = row["Code"].to_s.split(";").map(&:strip)
        # "Ca": the trade was cancelled.
        return nil if codes.include?("Ca")

        quantity = money(row["Quantity"]) || BigDecimal("0")
        proceeds = money(row["Proceeds"]) || BigDecimal("0")
        fee      = money(row["Comm/Fee"]) || BigDecimal("0")
        option   = category.include?("Option")
        kind = if option then K::Option
        elsif quantity.positive?
          # A closing buy can only close a short.
          if codes.include?("R") then K::Reinvest
          elsif codes.include?("C") then K::BuyToCover
          else K::Buy
          end
        else
          # An opening sell opens a short.
          codes.include?("O") ? K::ShortSale : K::Sell
        end

        Activity.new(
          kind:          kind,
          trade_date:    date(row["Date/Time"], DATE_FORMATS),
          action:        "#{category} #{quantity.negative? ? 'sell' : 'buy'}#{codes.any? ? " (#{codes.join(';')})" : ''}",
          description:   text(row["Symbol"]),
          symbol:        option ? nil : symbol(row["Symbol"]),
          security_type: category == "Stocks" ? "Stock" : text(category),
          quantity:      size_of(quantity),
          price:         unsigned(row["T. Price"]),
          amount:        proceeds + fee,
          fees:          size_of(fee),
          basis:         kind == K::Sell ? unsigned(row["Basis"]) : nil,
          account_number: text(row["Account"]),
          currency:      text(row["Currency"])
        )
      end

      sig { params(row: T::Hash[T.untyped, T.untyped], kind: Activity::Kind).returns(Activity) }
      def cash_event(row, kind)
        description = row["Description"].to_s.strip
        match = SECURITY.match(description)
        Activity.new(
          kind:           kind,
          trade_date:     date(row["Date"] || row["Settle Date"], DATE_FORMATS),
          action:         row["Section"].to_s,
          description:    description.presence,
          symbol:         match && symbol(match[1]),
          isin:           match && match[2],
          amount:         money(row["Amount"]),
          account_number: text(row["Account"]),
          currency:       text(row["Currency"])
        )
      end

      sig { params(row: T::Hash[T.untyped, T.untyped]).returns(Activity) }
      def corporate_action(row)
        description = row["Description"].to_s.strip
        match = SECURITY.match(description)
        Activity.new(
          kind:           description.match?(/split/i) ? K::Split : K::CorporateAction,
          trade_date:     date(row["Date/Time"] || row["Report Date"], DATE_FORMATS),
          action:         "Corporate Actions",
          description:    description.presence,
          symbol:         match && symbol(match[1]),
          isin:           match && match[2],
          quantity:       size_of(money(row["Quantity"])),
          amount:         money(row["Proceeds"]),
          account_number: text(row["Account"]),
          currency:       text(row["Currency"])
        )
      end

      sig { params(row: T::Hash[T.untyped, T.untyped]).returns(Activity) }
      def transfer(row)
        quantity = money(row["Qty"] || row["Quantity"]) || BigDecimal("0")
        inbound  = row["Direction"].to_s.casecmp?("In") || (row["Direction"].blank? && quantity.positive?)
        cash     = row["Asset Category"].to_s.casecmp?("Cash") || quantity.zero?
        kind = if cash
          (money(row["Cash Amount"]) || 0).negative? ? K::CashOut : K::CashIn
        else
          inbound ? K::TransferIn : K::TransferOut
        end

        Activity.new(
          kind:           kind,
          trade_date:     date(row["Date"], DATE_FORMATS),
          action:         "Transfer #{row['Direction']}".strip,
          description:    [ text(row["Type"]), text(row["Xfer Company"]) ].compact.join(" · ").presence,
          symbol:         cash ? nil : symbol(row["Symbol"]),
          quantity:       size_of(quantity),
          price:          unsigned(row["Xfer Price"]),
          amount:         cash ? money(row["Cash Amount"]) : unsigned(row["Market Value"]),
          account_number: text(row["Account"]),
          currency:       text(row["Currency"])
        )
      end
    end
  end
end
