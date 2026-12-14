namespace :import do
  desc "Import a CSV (auto-detects the format). Usage: rake import:csv FILE=path/to.csv [BROKER=Parametric] " \
       "[PRESET=schwab|fidelity|vanguard|interactive_brokers|robinhood] [ACCOUNT_ID=uuid]"
  task csv: :environment do
    file = ENV["FILE"] or abort "FILE=path/to.csv is required"
    broker = ENV["BROKER"]
    account = ENV["ACCOUNT_ID"].presence && Account.find(ENV["ACCOUNT_ID"])

    record = CsvImport.create!(source_filename: File.basename(file), broker_name: broker, status: :pending,
                               preset: ENV["PRESET"].presence, target_account: account)
    result = Importers::Dispatcher.new(source: file, default_broker: broker, csv_import: record, target_account: account).call

    puts "Kind: #{record.kind}#{record.preset ? " (#{record.preset})" : ''}"
    puts "Imported: #{result.imported}"
    puts "Skipped (already present): #{result.skipped}"
    if result.errors.any?
      puts "Errors: #{result.errors.size}"
      result.errors.first(5).each { |e| puts "  - #{e[:error]}" }
    end
  end
end
