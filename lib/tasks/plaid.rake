# typed: false
# frozen_string_literal: true

namespace :plaid do
  # Plaid re-issues investment transaction ids at some institutions, and the
  # sync used to import the same row again under each new id. The sync no
  # longer does; this removes the copies already made, by comparing the
  # ledger with what Plaid reports for the last two years
  # (Plaid::PruneReissuedInvestmentTransactions). Positions rebuild
  # themselves as rows go.
  #
  #   bin/rails plaid:prune_reissued            # lists what would go
  #   bin/rails plaid:prune_reissued APPLY=1    # removes it
  desc "Remove investment transactions imported more than once under re-issued Plaid ids (APPLY=1 to delete)"
  task prune_reissued: :environment do
    apply = ENV["APPLY"] == "1"
    failed = false
    puts "Reading two years of investment history from Plaid. If Plaid rate-limits the read, this waits about a " \
         "minute and carries on."

    PlaidItem.unscoped.find_each do |item|
      Current.set(household: item.household) do
        result = Plaid::PruneReissuedInvestmentTransactions.new(item, dry_run: !apply).call
        puts "#{item.institution_name || item.id}: Plaid reports #{result.plaid_rows} rows, " \
             "#{result.surplus.size} surplus in the ledger, #{result.removed} removed"
        result.surplus.group_by { |r| [ r.account&.name, r.trade_date, r.description, r.amount_usd.to_f ] }
              .sort_by { |(_, date, *), _| date }
              .each { |(account, date, text, amount), rows| puts "  #{date} #{account}: #{rows.size} x #{amount} #{text}" }
        if result.dropped.any?
          puts "  Of those, Plaid no longer reports these as they stand; one of each is kept:"
          result.dropped.group_by { |r| [ r.account&.name, r.trade_date, r.description, r.amount_usd.to_f ] }
                .each { |(account, date, text, amount), rows| puts "    #{date} #{account}: #{rows.size} x #{amount} #{text}" }
        end
        if result.doubled.any?
          puts "  Plaid reports these accounts twice over (every transaction as two identical rows). One of each is kept:"
          result.doubled.group_by(&:account).each do |account, stretches|
            months = stretches.filter_map(&:month).sort.map { |m| m.strftime("%Y-%m") }
            puts "    #{account.name}: #{months.any? ? months.join(', ') : 'the whole window'}"
          end
        end
        if result.repeats.any?
          puts "  Plaid itself reports these more than once, under separate ids. They are kept as Plaid reports them:"
          result.repeats.sort_by { |group, _| group.first.txn.date }.each do |group, held|
            txn = group.first.txn
            securities = group.map { |c| c.security&.ticker || "no security" }.tally.map { |name, n| "#{n} #{name}" }.join(", ")
            puts "    #{txn.date} #{group.first.account.name}: #{group.size} x #{txn.amount.to_f.abs} #{txn.name} " \
                 "(#{securities}; ledger holds #{held})"
          end

          # DETAIL=n prints everything Plaid sent for the copies in the n most
          # recent of those groups, to see what tells the copies apart.
          result.repeats.sort_by { |group, _| group.first.txn.date }.last(ENV["DETAIL"].to_i).each do |group, _|
            puts "    --- #{group.first.txn.date} #{group.first.txn.name}"
            group.each { |c| puts "      #{c.txn.respond_to?(:to_hash) ? c.txn.to_hash.to_json : c.txn.inspect}" }
          end
        end
      rescue Plaid::ApiError, Plaid::InvestmentTransactionSync::IncompleteWindow => e
        failed = true
        info = e.is_a?(Plaid::ApiError) ? Plaid::ErrorInfo.from(e) : nil
        reason = info ? [ info.code.presence, info.message ].compact.join(": ").presence || e.message : e.message
        puts "#{item.institution_name || item.id}: not checked, nothing changed (#{reason})"
      end
    end

    if failed
      puts "Not every connection could be read. Run it again in a few minutes."
    else
      puts apply ? "Done." : "Dry run. Re-run with APPLY=1 to remove these rows."
    end
  end
end
