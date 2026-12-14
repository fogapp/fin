# typed: strict

module Importers
  module Presets
    # A file read through one preset: each record beside the Activity it
    # reads as, or why it can't be read. Shared by the importer and the
    # preview, so the dialog's verdict is the import's.
    class Reading
      extend T::Sig

      class Entry < T::Struct
        const :record, Preset::Record
        # nil for a row that isn't a transaction (a totals line) or can't be read.
        const :activity, T.nilable(Activity)
        const :error, T.nilable(String)
      end

      sig { returns(Preset) }
      attr_reader :preset

      sig { params(preset: Preset, text: String).void }
      def initialize(preset:, text:)
        @preset = preset
        @lines  = T.let(Presets.lines(text), T::Array[String])
      end

      sig { returns(T::Boolean) }
      def header?
        !@preset.header_line(@lines).nil?
      end

      sig { returns(T::Array[Entry]) }
      def entries
        @entries ||= T.let(read, T.nilable(T::Array[Entry]))
      end

      # Entries that are transactions or failed to read — not totals rows.
      sig { returns(T::Array[Entry]) }
      def rows
        entries.select { |e| e.activity || e.error }
      end

      sig { returns(T::Array[String]) }
      def account_numbers
        entries.filter_map { |e| e.activity&.account_number }.uniq
      end

      # Whether some transaction names no account, so the import needs one.
      sig { returns(T::Boolean) }
      def needs_account?
        entries.any? { |e| (activity = e.activity) && activity.account_number.nil? }
      end

      private

      sig { returns(T::Array[Entry]) }
      def read
        preamble = @preset.preamble(@lines)
        @preset.records(@lines).map do |record|
          Entry.new(record: record, activity: @preset.activity(record, preamble))
        rescue Preset::RowError, ArgumentError => e
          Entry.new(record: record, error: e.message)
        end
      end
    end
  end
end
