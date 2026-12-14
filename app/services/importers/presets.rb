# typed: strict

require "csv"

module Importers
  # Named presets for brokers' native transaction-history CSV exports —
  # Schwab, Fidelity, Vanguard, Interactive Brokers and Robinhood — mapped
  # onto Fin's investment ledger (BrokerExportCsv). A file is matched by its
  # header row wherever it sits under the export's preamble; the import
  # dialog can name the preset instead when detection can't decide.
  module Presets
    extend T::Sig

    sig { returns(T::Array[Preset]) }
    def self.all
      @all ||= T.let(
        [ Schwab.new, Fidelity.new, Vanguard.new, InteractiveBrokers.new, Robinhood.new ],
        T.nilable(T::Array[Preset])
      )
    end

    sig { params(key: T.nilable(String)).returns(T.nilable(Preset)) }
    def self.find(key)
      all.find { |preset| preset.key == key }
    end

    # Every preset whose header the file has. One is a match; more than one
    # is for the person importing to settle.
    sig { params(lines: T::Array[String]).returns(T::Array[Preset]) }
    def self.detect(lines)
      all.select { |preset| preset.header_line(lines) }
    end

    # {key:, label:} for each preset, for the import dialog's picker.
    sig { returns(T::Array[T::Hash[Symbol, String]]) }
    def self.options
      all.map { |preset| { key: preset.key, label: preset.label } }
    end

    # The file's text, BOM stripped, from a path or an IO (left rewound).
    sig { params(source: T.untyped).returns(String) }
    def self.read(source)
      data = if source.respond_to?(:read)
        source.rewind if source.respond_to?(:rewind)
        source.read.to_s.dup.tap { source.rewind if source.respond_to?(:rewind) }
      else
        File.binread(source.to_s)
      end
      text(data)
    end

    sig { params(data: String).returns(String) }
    def self.text(data)
      data = data.dup.force_encoding("UTF-8")
      data = data.encode("UTF-8", "Windows-1252") unless data.valid_encoding?
      data.delete_prefix("﻿")
    end

    sig { params(text: String).returns(T::Array[String]) }
    def self.lines(text)
      text.split(/\r\n|\r|\n/)
    end

    # One line's cells, stripped. A line that isn't valid CSV (a
    # disclaimer with a stray quote) reads as one cell.
    sig { params(line: String).returns(T::Array[String]) }
    def self.cells(line)
      (CSV.parse_line(line, liberal_parsing: true) || []).map { |cell| cell.to_s.strip }
    rescue CSV::MalformedCSVError
      [ line.strip ]
    end
  end
end
