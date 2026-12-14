# typed: strict

module Plaid
  # How many transactions a set of fetched investment rows really stands for,
  # per fingerprint, when Plaid reports an account's transactions twice.
  #
  # For one JPMorgan account Plaid began returning every transaction — trades,
  # dividends, interest, the advisory fee — as two rows identical in every
  # field but investment_transaction_id. Nothing in a pair tells its halves
  # apart, so the pair can't be judged on its own: two equal fills on one day
  # look the same. What gives a doubled feed away is that it doubles
  # *everything*. In an ordinary account a repeated row is a rare exception;
  # here it is every row.
  #
  # So an account is judged over a stretch of its rows — the whole fetch, and
  # each calendar month within it, since a feed starts doubling at some point
  # in a longer history. A stretch with at least MIN_KINDS distinct
  # transactions, nearly all of them (SHARE) reported an even number of times,
  # is doubled, and each count in it is halved (rounding up, so a row reported
  # once still counts once and four equal rows count as two real ones).
  module DoubledFeed
    extend T::Sig

    MIN_KINDS = 4
    SHARE     = T.let(Rational(9, 10), Rational)

    Stretch = Struct.new(:account, :month, keyword_init: true) # month nil: the whole fetch

    Verdict = Struct.new(:counts, :doubled, keyword_init: true)

    # counts: fingerprint → transactions it stands for.
    # doubled: the stretches judged doubled, for reporting.
    sig { params(candidates: T::Array[InvestmentTransactionSync::Candidate]).returns(Verdict) }
    def self.judge(candidates)
      counts  = candidates.group_by(&:fingerprint).transform_values(&:size)
      doubled = T.let([], T::Array[Stretch])
      halve   = Set.new

      candidates.group_by(&:account).each do |account, rows|
        stretches = { nil => rows }.merge(rows.group_by { |c| c.txn.date.to_date.beginning_of_month })
        stretches.each do |month, stretch|
          kinds = stretch.map(&:fingerprint).uniq
          next unless doubled?(kinds, counts)

          doubled << Stretch.new(account: account, month: month)
          halve.merge(kinds)
        end
      end

      halve.each { |fingerprint| counts[fingerprint] = (counts.fetch(fingerprint) + 1) / 2 }
      Verdict.new(counts: counts, doubled: doubled)
    end

    sig { params(kinds: T::Array[InvestmentFingerprint::Key], counts: T::Hash[InvestmentFingerprint::Key, Integer]).returns(T::Boolean) }
    def self.doubled?(kinds, counts)
      return false if kinds.size < MIN_KINDS

      even = kinds.count { |fingerprint| counts.fetch(fingerprint).even? }
      Rational(even, kinds.size) >= SHARE
    end
    private_class_method :doubled?
  end
end
