# typed: strict

require "csv"

module Importers
  module Presets
    # A broker's native transaction-history export: how to recognise it, where
    # its header row is, and how each of its rows reads as an Activity.
    #
    # Most exports are one header row and its records, with a preamble before
    # (Schwab's "Transactions for account ..." line, Fidelity's blank lines,
    # Vanguard's holdings section) and a footer after (totals, disclaimers).
    # The default #records finds the header anywhere in the first
    # HEADER_SCAN_LINES and stops reading at the first line that isn't a
    # record. A format that isn't one table (Interactive Brokers' statement)
    # overrides #header_line and #records.
    class Preset
      extend T::Sig

      extend T::Helpers

      abstract!

      # A row the preset can't read: a date it can't parse, an amount that
      # isn't a number. Reported against the row; the rest still import.
      class RowError < StandardError; end

      # Where in the file a header can be: preambles run a few lines,
      # Vanguard's holdings section a few dozen.
      HEADER_SCAN_LINES = 200

      # A record: its line number in the file (1-based, as an editor shows
      # it) and its cells by header.
      Record = Struct.new(:line, :fields, keyword_init: true)

      sig { abstract.returns(String) }
      def key; end

      # "Schwab", as the import dialog names it.
      sig { abstract.returns(String) }
      def label; end

      # The Broker an account found only by its number is filed under.
      sig { abstract.returns(String) }
      def broker_name; end

      # Whether this row of cells is this preset's header row.
      sig { abstract.params(cells: T::Array[String]).returns(T::Boolean) }
      def header?(cells); end

      # The record as an Activity, or nil for a row that isn't a
      # transaction (a totals line). Raises RowError for a transaction row
      # it can't read.
      sig { abstract.params(record: Record, preamble: T::Array[String]).returns(T.nilable(Activity)) }
      def activity(record, preamble); end

      # The columns the header is recognised by, for the message when a
      # file chosen as this preset doesn't have them.
      sig { abstract.returns(T::Array[String]) }
      def signature; end

      # 0-based index of the header line in `lines`, or nil.
      sig { params(lines: T::Array[String]).returns(T.nilable(Integer)) }
      def header_line(lines)
        lines.first(HEADER_SCAN_LINES).index { |line| header?(Presets.cells(line)) }
      end

      sig { params(lines: T::Array[String]).returns(T::Array[Record]) }
      def records(lines)
        start = header_line(lines)
        return [] if start.nil?

        headers = Presets.cells(T.must(lines[start]))
        out = T.let([], T::Array[Record])
        # Parsed as CSV rather than line by line: a quoted cell can span
        # lines (Robinhood's "Amazon\nCUSIP: 023135106").
        csv = CSV.new(lines.drop(start + 1).join("\n"), liberal_parsing: true)
        consumed = T.let(0, Integer)
        begin
          csv.each do |row|
            first_line = start + consumed + 2
            consumed = csv.lineno
            cells = row.map { |cell| cell.to_s.strip }
            next if cells.all?(&:empty?)
            # Footer: a disclaimer paragraph, a "Transactions Total" line, the
            # next section's header — anything not shaped like a record.
            break if footer?(cells, headers)

            out << Record.new(line: first_line, fields: headers.zip(cells).to_h)
          end
        rescue CSV::MalformedCSVError
          # A disclaimer with a stray quote: the table ended before it.
        end
        out
      end

      # Lines before the header (account numbers often live there).
      sig { params(lines: T::Array[String]).returns(T::Array[String]) }
      def preamble(lines)
        start = header_line(lines)
        start ? lines.first(start) : []
      end

      private

      # A line ends the table when it fills too few columns to be a record:
      # disclaimers are one long cell, totals lines a label and a number.
      sig { params(cells: T::Array[String], headers: T::Array[String]).returns(T::Boolean) }
      def footer?(cells, headers)
        cells.count { |c| !c.strip.empty? } < 2 || cells.size < (headers.size / 2.0).ceil
      end

      # --- Parsing helpers shared by the presets -------------------------

      # "$1,234.56", "-$12.00", "($12.00)", "1,234.5", "" -> BigDecimal / nil.
      sig { params(value: T.nilable(String)).returns(T.nilable(BigDecimal)) }
      def money(value)
        text = value.to_s.strip
        return nil if text.empty? || text == "--" || text == "-"

        negative = text.start_with?("(") && text.end_with?(")")
        text = text.delete("()$,+  ")
        negative ||= text.start_with?("-")
        text = text.delete("-")
        return nil if text.empty?
        raise RowError, "“#{value}” isn't a number" unless text.match?(/\A\d*\.?\d+(?:[eE]-?\d+)?\z/)

        number = BigDecimal(text)
        negative ? -number : number
      end

      sig { params(value: T.nilable(String)).returns(T.nilable(BigDecimal)) }
      def unsigned(value)
        money(value)&.abs
      end

      # A share count or charge as an unsigned amount, nil when there is none.
      sig { params(value: T.nilable(BigDecimal)).returns(T.nilable(BigDecimal)) }
      def size_of(value)
        value.nil? || value.zero? ? nil : value.abs
      end

      US_DATE = T.let([ "%m/%d/%Y" ].freeze, T::Array[String])

      # Parses the first date-looking part of `value` against `formats`;
      # Schwab's "04/15/2026 as of 04/12/2026" reads as the first date.
      sig { params(value: T.nilable(String), formats: T::Array[String]).returns(Date) }
      def date(value, formats = US_DATE)
        text = value.to_s.strip
        raise RowError, "There's no date" if text.empty?

        token = text.split(/\s+as of\s+|,\s*|\s+|;/).first.to_s
        formats.each do |format|
          return Date.strptime(token, format)
        rescue Date::Error
          next
        end
        raise RowError, "“#{value}” isn't a date Fin can read"
      end

      sig { params(value: T.nilable(String), formats: T::Array[String]).returns(T.nilable(Date)) }
      def optional_date(value, formats = US_DATE)
        value.to_s.strip.empty? ? nil : date(value, formats)
      rescue RowError
        nil
      end

      sig { params(value: T.nilable(String)).returns(T.nilable(String)) }
      def text(value)
        value.to_s.strip.presence
      end

      # A ticker as the broker prints it, without footnote marks
      # (Fidelity's "SPAXX**") or a placeholder for "none".
      sig { params(value: T.nilable(String)).returns(T.nilable(String)) }
      def symbol(value)
        cleaned = value.to_s.strip.delete("*").upcase
        return nil if cleaned.empty? || %w[-- N/A NONE].include?(cleaned)

        cleaned
      end

      # A US CUSIP is 9 characters with at least one digit; brokers print
      # bonds and CDs by CUSIP where a ticker would be.
      sig { params(value: T.nilable(String)).returns(T::Boolean) }
      def cusip?(value)
        value.to_s.match?(/\A(?=.*\d)[0-9A-Z]{9}\z/)
      end
    end
  end
end
