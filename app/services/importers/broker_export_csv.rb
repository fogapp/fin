# typed: strict

module Importers
  # Imports a broker's native transaction-history export through its preset
  # (Importers::Presets): each row is read as an Activity and lands in the
  # investment ledger under the transaction type its kind maps to.
  #
  # Accounts: a file that names no account (Schwab's and Fidelity's
  # single-account downloads, Robinhood) imports into target_account. One
  # that names a single account also imports there when the dialog chose
  # one. One that names several (Fidelity's all-accounts download, Vanguard)
  # files each row under the account with that number — the target when its
  # last four digits match, otherwise an existing account of the preset's
  # broker with those last four, otherwise a new account under that broker.
  #
  # Idempotent three ways (RowImport): source_row_hash — the row's own cells
  # plus the preset and account, with a per-file occurrence counter for
  # genuinely identical rows; the row's content against what the account
  # already holds, which survives the broker reshaping its export; and the
  # dates a bank connection already supplies for the account.
  class BrokerExportCsv < T::Struct
    include RowImport

    # The file as a whole can't be imported with this preset; the message
    # is for the person importing.
    class ReadError < StandardError; end

    const :source, T.untyped # rubocop:disable Sorbet/ForbidUntypedStructProps
    const :preset, Presets::Preset
    const :csv_import, T.nilable(CsvImport), default: nil
    const :target_account, T.nilable(Account), default: nil

    A = Presets::Activity

    private

    sig { void }
    def prepare!
      @reading = T.let(Presets::Reading.new(preset: preset, text: Presets.read(source)), T.nilable(Presets::Reading))
      reading = T.must(@reading)
      raise ReadError, "No row matches #{preset.label}'s columns (#{preset.signature.join(', ')})" unless reading.header?
      if reading.needs_account? && target_account.nil?
        raise ReadError, "#{preset.label}'s export doesn't say which account it's for — import it from that account"
      end

      @entries = T.let(reading.rows.to_h { |entry| [ entry.record.line, entry ] }, T.nilable(T::Hash[Integer, Presets::Reading::Entry]))
      @accounts = T.let({}, T.nilable(T::Hash[T.nilable(String), Account]))
      @types = T.let({}, T.nilable(T::Hash[A::Kind, TransactionType]))
    end

    # The preset's records, as CSV rows so RowImport's loop, blank-row skip
    # and error collection apply unchanged.
    sig { params(block: T.proc.params(arg0: T.any(CSV::Row, T::Array[T.untyped])).void).void }
    def each_row(&block)
      T.must(@entries).each_value do |entry|
        @entry = T.let(entry, T.nilable(Presets::Reading::Entry))
        fields = entry.record.fields
        block.call(CSV::Row.new(fields.keys.map(&:to_s), fields.values))
      end
    end

    sig { params(row: CSV::Row, result: T.untyped).void }
    def import_row!(row, result)
      entry = T.must(@entry)
      raise ArgumentError, "Line #{entry.record.line}: #{entry.error}" if entry.error
      activity = T.must(entry.activity)

      account = account_for(activity)
      hash = dedup_row_hash(row, scope: "#{preset.key}:#{account.id}")
      attributes = ledger_attributes(activity).merge(account: account)
      held = ledger_holds?(investment_key(attributes)) { investment_rows_like(attributes) }

      return skip!(result, ALREADY_IMPORTED) if ::InvestmentTransaction.exists?(source_row_hash: hash)
      if (covered = brokerage_connection_covers?(account, attributes))
        return skip!(result, covered)
      end
      return skip!(result, ALREADY_HELD) if held

      ::InvestmentTransaction.create!(**attributes, source_row_hash: hash, origin: LedgerOrigin::FILE)
      result.imported += 1
    end

    sig { params(activity: A).returns(T::Hash[Symbol, T.untyped]) }
    def ledger_attributes(activity)
      kind   = activity.kind
      amount = activity.amount
      # Fees and taxes are stored as charges: positive, a refund negative.
      stored = if A::CHARGES.include?(kind)
        amount && -amount
      elsif A::INCOME.include?(kind)
        amount
      else
        amount&.abs
      end
      cost   = activity.acquisition_cost || activity.basis
      income = A::INCOME.include?(kind) ? amount : nil
      tax    = kind == A::Kind::TaxWithheld ? stored : nil
      usd    = activity.currency.nil? || activity.currency == "USD"

      {
        security:          security_for(activity),
        transaction_type:  type_for(kind),
        trade_date:        activity.trade_date,
        settlement_date:   activity.settlement_date,
        quantity:          A::SHARE_KINDS.include?(kind) ? activity.quantity : nil,
        local_currency:    activity.currency || "USD",
        # A row in another currency keeps its local amounts only: converting
        # needs that day's rate, which the file doesn't carry.
        price_usd:         usd ? activity.price : nil,
        price_local:       activity.price,
        amount_usd:        usd ? stored : nil,
        amount_local:      stored,
        cost_usd:          usd ? cost : nil,
        cost_local:        cost,
        income_usd:        usd ? income : nil,
        income_local:      income,
        commissions_usd:   usd ? activity.fees : nil,
        commissions_local: activity.fees,
        tax_withheld:      usd ? tax : nil,
        description:       activity.description || activity.action
      }
    end

    sig { params(kind: A::Kind).returns(TransactionType) }
    def type_for(kind)
      T.must(@types)[kind] ||= begin
        type = A::TYPES.fetch(kind)
        TransactionType.find_or_create_by!(code: type.code) do |t|
          t.category = type.category
          t.code_description = type.description
        end
      end
    end

    # Cash rows and option contracts carry no instrument of their own.
    NO_SECURITY = T.let([ A::Kind::CashIn, A::Kind::CashOut, A::Kind::Option ].freeze, T::Array[A::Kind])

    sig { params(activity: A).returns(T.nilable(Security)) }
    def security_for(activity)
      return nil if NO_SECURITY.include?(activity.kind)
      return nil if activity.symbol.nil? && activity.cusip.nil? && activity.isin.nil?

      Instruments::Resolver.resolve!(
        instrument_class: instrument_class(activity),
        ticker:           activity.symbol,
        cusip:            activity.cusip,
        name:             Security.sanitize_name(activity.description),
        security_type:    activity.security_type,
        identifiers:      { isin: activity.isin }.compact
      )
    end

    sig { params(activity: A).returns(Instruments::InstrumentClass) }
    def instrument_class(activity)
      stated = Instruments::Resolver.classify_free_form(activity.security_type)
      return stated unless stated == Instruments::InstrumentClass::Other
      return Instruments::InstrumentClass::Bond if activity.symbol.nil? && activity.cusip
      # Five letters ending in X is the NASDAQ mutual fund convention.
      return Instruments::InstrumentClass::MutualFund if activity.symbol.to_s.match?(/\A[A-Z]{4}X\z/)

      Instruments::InstrumentClass::Equity
    end

    sig { params(activity: A).returns(Account) }
    def account_for(activity)
      number = activity.account_number
      T.must(@accounts)[number] ||= begin
        target = target_account
        if number.nil?
          T.must(target)
        elsif target && (T.must(@reading).account_numbers.size <= 1 || same_account?(target.account_number, number))
          target
        else
          find_or_create_account(number, activity.account_name)
        end
      end
    end

    sig { params(number: String, name: T.nilable(String)).returns(Account) }
    def find_or_create_account(number, name)
      exact = Account.find_by(account_number: number)
      return exact if exact

      broker = Broker.find_or_create_by!(name: preset.broker_name)
      candidates = broker.accounts.select { |a| same_account?(a.account_number, number) }
      return T.must(candidates.first) if candidates.one?

      Account.create!(broker: broker, account_number: number, account_type: "Brokerage",
                      name: [ preset.label, name, "…#{last_four(number)}" ].compact.join(" "))
    end

    # Accounts are often stored by their last four ("****1234", "...1234").
    sig { params(stored: String, number: String).returns(T::Boolean) }
    def same_account?(stored, number)
      a = last_four(stored)
      b = last_four(number)
      a.size == 4 && a == b
    end

    sig { params(number: String).returns(String) }
    def last_four(number)
      number.gsub(/\D/, "").last(4).to_s
    end
  end
end
