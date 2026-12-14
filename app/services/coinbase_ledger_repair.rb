# typed: strict

# Brings Coinbase rows booked before the December 2026 fix into line with
# how CoinbaseSyncer books them now.
#
# Until then every trade was booked in each wallet Coinbase lists it in, by
# the order's side: a purchase of ETH paid in USD was a purchase of ETH and
# a second "purchase" of USD, each carrying the commission. Two repairs:
#
#   - A fiat wallet holds no instrument. Its Coinbase rows are removed.
#   - In a coin wallet, a row is corrected in place where the syncer would
#     now book it differently: the coin a trade was paid with becomes a
#     sale, and the commission stays only on the traded asset's row.
#
# It reads Coinbase's own list for every wallet and judges each ledger row
# against it, so a row Coinbase no longer reports is left alone. Positions
# are rebuilt for every pair it touches.
class CoinbaseLedgerRepair
  extend T::Sig

  # was_*: how the row was booked when it was judged, for the report.
  Correction = Struct.new(:row, :type, :commission, :was_category, :was_commission, keyword_init: true)
  Result = Struct.new(:removed, :corrected, keyword_init: true)

  sig { params(dry_run: T::Boolean).void }
  def initialize(dry_run: true)
    @dry_run = dry_run
    @syncer  = T.let(CoinbaseSyncer.new, CoinbaseSyncer)
    @client  = T.let(CoinbaseClient.new, CoinbaseClient)
    @broker  = T.let(Broker.find_by(name: "Coinbase"), T.nilable(Broker))
  end

  sig { returns(Result) }
  def call
    result = Result.new(removed: [], corrected: [])
    return result if @broker.nil?

    @client.accounts.each do |acct|
      account = Account.find_by(broker: @broker, account_number: acct["id"])
      next unless account

      rows = InvestmentTransaction.where(account: account, origin: LedgerOrigin::COINBASE)
      if @syncer.fiat_wallet?(acct)
        result.removed.concat(rows.to_a)
      else
        result.corrected.concat(corrections(acct, rows))
      end
    end

    apply(result) unless @dry_run
    result
  end

  private

  sig { params(acct: T.untyped, rows: T.untyped).returns(T::Array[Correction]) }
  def corrections(acct, rows)
    by_id = rows.includes(:transaction_type).index_by(&:source_row_hash)
    return [] if by_id.empty?

    @syncer.transactions(acct["id"]).filter_map do |txn|
      row = by_id[txn["id"]]
      next unless row

      type, _quantity, _price, _amount, commission = @syncer.booking(txn, acct.dig("balance", "currency"))
      next if type.nil?
      next if row.transaction_type_id == type.id && row.commissions_usd.to_d == commission.to_d

      Correction.new(row: row, type: type, commission: commission,
                     was_category: row.transaction_type.category, was_commission: row.commissions_usd.to_d)
    end
  end

  sig { params(result: Result).void }
  def apply(result)
    pairs = Set.new
    # Bookkeeping, not household activity: nothing was bought or sold today.
    Workflows::Events.suppress do
      ActiveRecord::Base.transaction do
        result.removed.each do |row|
          pairs << [ row.account, row.security ]
          row.destroy!
        end
        result.corrected.each do |fix|
          pairs << [ fix.row.account, fix.row.security ]
          fix.row.update!(transaction_type: fix.type, commissions_usd: fix.commission)
        end
      end
    end

    pairs.each do |account, security|
      Positions::Rebuild.call(account: account, security: security) if account && security
    end
  end
end
