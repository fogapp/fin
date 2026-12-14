# typed: strict

module CashTransactions
  # The change feed behind GET /api/v1/cash_transactions/changes: a
  # household's transactions in the order they last changed, oldest change
  # first, so a reader that keeps the cursor hears about every new or
  # changed row exactly as often as it changes.
  #
  # Order and cursor are (updated_at, id). A row moves to the end of the
  # feed whenever it is saved, and when a link is added to or removed from
  # it (TransactionLink touches it). A deleted row simply stops appearing:
  # there are no tombstones, and GET /cash_transactions/:id answers 404.
  # Writes that skip updated_at (the bulk classification updates) do not
  # move a row.
  class ChangeFeed
    extend T::Sig

    DEFAULT_PER = 100
    MAX_PER = 500

    # `after` was not a cursor this feed issued.
    class InvalidCursor < StandardError; end

    class Page < T::Struct
      const :transactions, T::Array[CashTransaction]
      # Where to resume. The cursor passed in, unchanged, when nothing is new.
      const :cursor, String
    end

    CURSOR_FORMAT = /\Av1:(\d{1,16}):(\h{8}-\h{4}-\h{4}-\h{4}-\h{12})\z/

    sig { params(after: T.nilable(String), per: T.untyped, includes: T::Array[T.untyped]).returns(Page) }
    def self.page(after:, per:, includes: [])
      position = decode(after)
      limit = per.present? ? per.to_i.clamp(1, MAX_PER) : DEFAULT_PER

      scope = CashTransaction.all
      if position
        scope = scope.where("(cash_transactions.updated_at, cash_transactions.id) > (?, ?)", position[0], position[1])
      end
      rows = scope.order(:updated_at, :id).limit(limit).includes(includes).to_a

      last = rows.last
      Page.new(transactions: rows, cursor: last ? encode(last) : after.to_s)
    end

    # Opaque to readers: the last row's updated_at in microseconds, which
    # is all Postgres keeps, and its id.
    sig { params(row: CashTransaction).returns(String) }
    def self.encode(row)
      at = row.updated_at
      Base64.urlsafe_encode64("v1:#{at.to_i * 1_000_000 + at.usec}:#{row.id}", padding: false)
    end

    sig { params(cursor: T.nilable(String)).returns(T.nilable([ ActiveSupport::TimeWithZone, String ])) }
    def self.decode(cursor)
      return nil if cursor.blank?

      match = CURSOR_FORMAT.match(Base64.urlsafe_decode64(cursor))
      raise InvalidCursor, "after is not a cursor this feed issued" if match.nil?

      [ Time.zone.at(Rational(T.must(match[1]).to_i, 1_000_000)), T.must(match[2]) ]
    rescue ArgumentError
      raise InvalidCursor, "after is not a cursor this feed issued"
    end
    private_class_method :decode
  end
end
