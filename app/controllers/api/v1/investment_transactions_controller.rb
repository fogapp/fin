# typed: true

module Api
  module V1
    class InvestmentTransactionsController < BaseController
      include Api::Render::Concerns::SerializesInvestmentTransaction

      INDEX_DEFAULT_LIMIT = 200
      # `limit=all` is an explicit opt-in for the Investments › Transactions
      # page, which filters/sorts/pages the full ledger client-side (a few
      # thousand rows). It still gets a ceiling so no request can serialize
      # an unbounded table; the numeric-limit ceiling is the shared
      # MAX_TRANSACTION_LIMIT.
      ALL_LIMIT = 10_000

      def index
        scope = ::InvestmentTransaction.all
        scope = scope.where(account_id: params[:account_id]) if params[:account_id].present?
        scope = scope.where(security_id: params[:security_id]) if params[:security_id].present?

        limit, offset =
          if params[:limit] == "all"
            [ ALL_LIMIT, 0 ]
          else
            window_params(default: INDEX_DEFAULT_LIMIT, max: MAX_TRANSACTION_LIMIT)
          end
        render json: all_for(scope, limit: limit, offset: offset)
      end

      def create
        type     = TransactionType.find_by!(category: params.require(:transaction_type))
        account  = Account.find(params.require(:account_id))
        security = params[:security_id].present? ? Security.find(params[:security_id]) : nil

        trade_date  = Date.parse(params.require(:trade_date))
        quantity    = params[:quantity].presence&.to_d
        price_usd   = params[:price_usd].presence&.to_d
        amount_usd  = params[:amount_usd].presence&.to_d
        description = params[:description].presence

        # A manual entry has no provider id to deduplicate on, so the client
        # names the submission: a retry or double click with the same
        # idempotency_key answers with the row the first one made.
        row_hash = manual_row_hash(params[:idempotency_key].presence)
        if (existing = InvestmentTransaction.find_by(source_row_hash: row_hash))
          return render json: serialize_transaction(existing), status: :ok
        end

        # quantity × price is what an acquisition cost. A disposal's is its
        # proceeds, not the basis it gives up — left blank, the ledger
        # relieves the average cost instead (Positions::Ledger).
        disposal   = Positions::Rebuild::OUTBOUND_CATEGORIES.include?(type.category)
        cost_usd   = quantity && price_usd && !disposal ? (quantity * price_usd).abs : nil
        income_usd = InvestmentTransaction::INCOME_CATEGORIES.include?(type.category) ? amount_usd : nil

        txn = InvestmentTransaction.create!(
          account:          account,
          security:         security,
          transaction_type: type,
          trade_date:       trade_date,
          quantity:         quantity,
          price_usd:        price_usd,
          price_local:      price_usd,
          amount_usd:       amount_usd,
          amount_local:     amount_usd,
          cost_usd:         cost_usd,
          cost_local:       cost_usd,
          income_usd:       income_usd,
          income_local:     income_usd,
          description:      description,
          local_currency:   "USD",
          source_row_hash:  row_hash,
          origin:           LedgerOrigin::MANUAL
        )

        RecalculatePositionService.new(transaction: txn).call

        render json: serialize_transaction(txn), status: :created
      rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotUnique => e
        # The same submission, twice at once: the other request won the row.
        winner = row_hash && InvestmentTransaction.find_by(source_row_hash: row_hash)
        raise e unless winner

        render json: serialize_transaction(winner), status: :ok
      end

      def reprocess
        txn  = InvestmentTransaction.includes(:transaction_type, :account, :security).find(params[:id])
        snap = RecalculatePositionService.new(transaction: txn).call
        if snap
          render json: { status: "updated", as_of_date: snap.as_of_date, market_value: snap.market_value.to_f }
        else
          render json: { status: "skipped", reason: "not a purchase or sale" }
        end
      end

      private

      # The key is scoped to the household, so two households (or a guess)
      # can never land on each other's row. Without one, every request is a
      # new entry, as it always was.
      def manual_row_hash(key)
        seed = key ? "#{Current.household&.id}:#{key}" : SecureRandom.hex(16)
        Digest::SHA256.hexdigest("manual:#{seed}")
      end
    end
  end
end
