# typed: false
# frozen_string_literal: true

# One-off repairs for rows ingested before the December 2026 idempotency
# work. Each lists what it would do and changes nothing without APPLY=1.

namespace :coinbase do
  # Coinbase trades used to be booked in every wallet they touched
  # (CoinbaseLedgerRepair): removes the rows in fiat wallets and corrects the
  # direction and commission of the rest.
  #
  #   bin/rails coinbase:repair            # lists what would change
  #   bin/rails coinbase:repair APPLY=1    # changes it
  desc "Repair Coinbase trades booked on both wallets before the Dec 2026 fix (APPLY=1 to change)"
  task repair: :environment do
    apply = ENV["APPLY"] == "1"
    money = ->(value) { format("%.2f", value.to_d) }

    Household.find_each do |household|
      Current.set(household: household) do
        next unless Coinbase.configured?

        result = CoinbaseLedgerRepair.new(dry_run: !apply).call
        puts "#{household.name}: #{result.removed.size} fiat-wallet rows to remove, #{result.corrected.size} rows to correct"

        result.removed.group_by { |r| [ r.account.name, r.transaction_type.category ] }.each do |(account, category), rows|
          puts "  remove  #{account}: #{rows.size} x #{category}, #{money.(rows.sum { |r| r.amount_usd.to_d })} in all, " \
               "#{money.(rows.sum { |r| r.commissions_usd.to_d })} commission"
        end
        result.corrected.each do |fix|
          row = fix.row
          puts "  correct #{row.trade_date} #{row.account.name}: #{money.(row.amount_usd)} #{row.description} — " \
               "#{fix.was_category} → #{fix.type.category}, commission #{money.(fix.was_commission)} → #{money.(fix.commission)}"
        end
        commission = result.removed.sum { |r| r.commissions_usd.to_d } +
                     result.corrected.sum { |f| f.was_commission - f.commission.to_d }
        puts "  commission counted twice: #{money.(commission)}"
      end
    end

    puts apply ? "Done." : "Dry run. Re-run with APPLY=1 to make these changes."
  end
end

namespace :ledger do
  # Removes one cash transaction that is a second copy of another: same
  # account, date and amount, same wording apart from case and spacing.
  # Refuses when the row has no such twin, so a wrong id can't delete a real
  # transaction.
  #
  #   bin/rails "ledger:remove_cash_duplicate[2268e77e-04d1-4fec-879d-2142b822f17c]"
  #   bin/rails "ledger:remove_cash_duplicate[2268e77e-04d1-4fec-879d-2142b822f17c]" APPLY=1
  desc "Remove a cash transaction that duplicates another in its account (APPLY=1 to delete)"
  task :remove_cash_duplicate, [ :id ] => :environment do |_, args|
    abort 'usage: bin/rails "ledger:remove_cash_duplicate[transaction id]"' if args[:id].blank?

    row = CashTransaction.unscoped.find_by(id: args[:id])
    abort "No cash transaction #{args[:id]}" if row.nil?

    Current.set(household: row.household) do
      wording = ->(text) { text.to_s.squish.downcase }
      twins = CashTransaction.where(account_id: row.account_id, transaction_date: row.transaction_date, amount: row.amount)
                             .where.not(id: row.id).select { |t| wording.(t.description) == wording.(row.description) }
      describe = ->(t) { "#{t.id}  #{t.transaction_date}  #{format('%.2f', t.amount)}  #{t.description}  (added #{t.created_at.to_date})" }

      abort "Not removed: nothing else in #{row.account&.name} matches it.\n  #{describe.(row)}" if twins.empty?

      puts "#{row.account&.name}"
      puts "  remove  #{describe.(row)}"
      twins.each { |t| puts "  keep    #{describe.(t)}" }

      if ENV["APPLY"] == "1"
        row.destroy!
        puts "Removed."
      else
        puts "Dry run. Re-run with APPLY=1 to remove it."
      end
    end
  end
end
