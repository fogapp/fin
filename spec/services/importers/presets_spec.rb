require "rails_helper"

RSpec.describe Importers::Presets do
  def fixture(name) = File.read(Rails.root.join("spec/fixtures/broker_exports/#{name}.csv"))
  def lines(name) = described_class.lines(described_class.text(fixture(name)))

  describe ".detect" do
    %w[schwab fidelity vanguard interactive_brokers robinhood].each do |name|
      it "recognises #{name}'s export by its header alone, past any preamble" do
        expect(described_class.detect(lines(name)).map(&:key)).to eq([ name ])
      end
    end

    it "recognises none of Fin's other formats" do
      [ "Date,Description,Amount", "Trade Date,Post Date,Tran Code,Tran Code Description,Description,Type,Amount USD",
        "Transaction Date,Post Date,Description,Category,Type,Amount,Memo" ].each do |header|
        expect(described_class.detect([ header, "x" ])).to be_empty
      end
    end
  end

  describe Importers::Dispatcher do
    let(:csv_import) { create(:csv_import) }
    let(:account)    { create(:account) }

    it "routes a detected broker export to its preset and records which" do
      path = Rails.root.join("spec/fixtures/broker_exports/robinhood.csv").to_s
      result = described_class.new(source: path, csv_import: csv_import, target_account: account).call

      expect(result.imported).to eq(9)
      expect(csv_import.reload).to have_attributes(kind: "transactions", preset: "robinhood")
    end

    it "reads with the preset the import names, and says so when the file isn't that broker's" do
      csv_import.update!(preset: "vanguard")
      source = StringIO.new(fixture("robinhood"))

      expect { described_class.new(source: source, csv_import: csv_import, target_account: account).call }
        .to raise_error(Importers::BrokerExportCsv::ReadError, /No row matches Vanguard's columns/)
    end

    it "asks which broker when a file matches more than one" do
      text = [ fixture("schwab"), fixture("robinhood") ].join("\n")

      expect { described_class.new(source: StringIO.new(text), csv_import: csv_import).call }
        .to raise_error(described_class::UnknownFormatError, /more than one broker's export \(Schwab, Robinhood\)/)
    end

    it "leaves Fin's own formats to their importers" do
      expect(Importers::SpreadsheetCsv).to receive(:new).and_return(double(call: :ok))
      described_class.new(source: StringIO.new("Date,Description,Amount\n01/02/2026,Tea,-3"), csv_import: csv_import,
                          target_account: account).call
      expect(csv_import.reload.preset).to be_nil
    end
  end

  describe Importers::Preview do
    let(:account) { create(:account) }

    it "previews a broker export through its preset" do
      result = described_class.new(csv: fixture("schwab"), account: account).call

      expect(result).to include(format: "transactions", format_label: "Schwab transactions export", ready: true,
                                preset: "schwab", detected_presets: [ "schwab" ], row_count: 11, invalid_row_count: 0)
      expect(result[:presets].map { |p| p[:key] }).to eq(%w[schwab fidelity vanguard interactive_brokers robinhood])
      expect(result[:sample].first).to eq(row: 3, date: "2026-03-28", description: "VANGUARD TOTAL STOCK MARKET ETF",
                                          amount: 1160.38, type: "Sold")
      expect(InvestmentTransaction.count).to eq(0)
    end

    it "isn't ready when the export names no account and none was chosen" do
      result = described_class.new(csv: fixture("robinhood"), account: nil).call

      expect(result[:ready]).to be(false)
      expect(result[:problems].first[:message]).to match(/doesn't say which account/)
    end

    it "takes an override, and reports a file that isn't that broker's" do
      result = described_class.new(csv: fixture("robinhood"), account: account, preset: "fidelity").call

      expect(result).to include(ready: false, preset: "fidelity", detected_presets: [ "robinhood" ])
      expect(result[:problems].first[:message]).to match(/No row has Fidelity's columns/)
    end

    it "treats 'auto' as detecting" do
      expect(described_class.new(csv: fixture("vanguard"), preset: "auto").call).to include(preset: "vanguard", ready: true)
    end

    it "carries the preset fields on Fin's own formats too" do
      result = described_class.new(csv: "Date,Description,Amount\n01/02/2026,Tea,-3\n", account: account).call

      expect(result).to include(format: "spreadsheet", preset: nil, detected_presets: [])
      expect(result[:presets]).not_to be_empty
    end

    it "asks which broker when the file matches more than one" do
      result = described_class.new(csv: [ fixture("schwab"), fixture("robinhood") ].join("\n"), account: account).call

      expect(result).to include(ready: false, preset: nil, detected_presets: %w[schwab robinhood])
      expect(result[:problems].first[:message]).to match(/pick which broker/)
    end
  end
end
