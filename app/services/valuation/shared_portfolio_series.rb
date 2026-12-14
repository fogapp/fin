# typed: strict

module Valuation
  # One PortfolioSeries computation per household and window, shared by
  # every reader on a page. The dashboard's portfolio chart and net worth ask
  # for the same trailing year at the same moment, and the Portfolio page's
  # history and performance figures ask for it again; each used to run the
  # whole engine — 3–8 s apiece on a cold cache in production — against the
  # same database, side by side.
  #
  # The series is always computed for the whole household, and a reader that
  # wants some accounts takes them from that result. Every holding belongs to
  # exactly one account's series, so the unscoped run already holds each
  # account's answer, and it is the run the Portfolio page shows.
  #
  # The key carries the household's DataVersion, so a committed write rotates
  # it. The TTL is short because market-price syncs don't bump that version,
  # and because the response caches above this one hold the result for much
  # longer — this entry only has to outlive one page load or one warm-up.
  module SharedPortfolioSeries
    extend T::Sig

    EXPIRES_IN = T.let(10.minutes, ActiveSupport::Duration)

    ByAccount = T.type_alias { T::Hash[String, T::Hash[Date, Float]] }
    # What one run keeps: every account's daily values and engine-made flows.
    Run = T.type_alias { { by_account: ByAccount, flows_by_account: ByAccount } }

    # PortfolioSeries.call_by_account for the household, narrowed to
    # `account_ids` when given. Returns {account_id => {Date => Float}}.
    sig { params(from: Date, to: Date, account_ids: T.nilable(T::Enumerable[String])).returns(ByAccount) }
    def self.by_account(from:, to: Date.current, account_ids: nil)
      narrow(household(from, to)[:by_account], account_ids)
    end

    # The summed daily totals, as PortfolioSeries.call returns them:
    # {"YYYY-MM-DD" => Float}, ascending.
    sig { params(from: Date, to: Date, account_ids: T.nilable(T::Enumerable[String])).returns(T::Hash[String, Float]) }
    def self.total(from:, to: Date.current, account_ids: nil)
      sum_by_date(by_account(from: from, to: to, account_ids: account_ids))
        .sort.to_h { |date, value| [ date.to_s, value.round(2).to_f ] }
    end

    # The totals with the engine's own flows, as
    # PortfolioSeries.call_with_flows returns them:
    # {values: {"YYYY-MM-DD" => Float}, flows: {Date => Float}}.
    sig do
      params(from: Date, to: Date, account_ids: T.nilable(T::Enumerable[String]))
        .returns({ values: T::Hash[String, Float], flows: T::Hash[Date, Float] })
    end
    def self.with_flows(from:, to: Date.current, account_ids: nil)
      flows = sum_by_date(narrow(household(from, to)[:flows_by_account], account_ids))
      {
        values: total(from: from, to: to, account_ids: account_ids),
        flows:  flows.reject { |_, value| value.abs < 0.005 }.transform_values { |value| value.round(2).to_f }
      }
    end

    sig { params(series_by_account: ByAccount, account_ids: T.nilable(T::Enumerable[String])).returns(ByAccount) }
    def self.narrow(series_by_account, account_ids)
      return series_by_account unless account_ids

      wanted = account_ids.to_set
      series_by_account.select { |account_id, _| wanted.include?(account_id) }
    end
    private_class_method :narrow

    sig { params(series_by_account: ByAccount).returns(T::Hash[Date, Float]) }
    def self.sum_by_date(series_by_account)
      totals = T.let({}, T::Hash[Date, Float])
      series_by_account.each_value do |series|
        series.each { |date, value| totals[date] = totals.fetch(date, 0.0) + value }
      end
      totals
    end
    private_class_method :sum_by_date

    sig { params(from: Date, to: Date).returns(Run) }
    def self.household(from, to)
      household_id = Current.household!.id
      key = [ "valuation", "portfolio_series", household_id, Households::DataVersion.current(household_id),
              Api::ResponseCache::CODE_VERSION, from.iso8601, to.iso8601 ]

      Rails.cache.read(key) || single_flight(key) do
        # Whoever held the lock ahead of us has usually just written it.
        Rails.cache.read(key) || run(from, to).tap { |result| Rails.cache.write(key, result, expires_in: EXPIRES_IN) }
      end
    end
    private_class_method :household

    # Plain hashes: the engine's carry default procs, which a cache store
    # can't serialize.
    sig { params(from: Date, to: Date).returns(Run) }
    def self.run(from, to)
      result = PortfolioSeries.call_by_account_with_flows(from: from, to: to)
      {
        by_account:       result.by_account.to_h { |account_id, series| [ account_id, {}.merge(series) ] },
        flows_by_account: result.flows_by_account.to_h { |account_id, flows| [ account_id, {}.merge(flows) ] }
      }
    end
    private_class_method :run

    # Runs the block while holding a Postgres advisory lock named for `key`,
    # so concurrent requests for the same series queue behind the first
    # instead of each computing it. Transaction-scoped: the lock is released
    # when the block's transaction ends, whichever way it ends.
    sig { type_parameters(:R).params(key: T::Array[T.untyped], block: T.proc.returns(T.type_parameter(:R))).returns(T.type_parameter(:R)) }
    def self.single_flight(key, &block)
      ActiveRecord::Base.transaction do
        name = ActiveRecord::Base.connection.quote(key.join("/"))
        # select_value, not execute: execute counts as a write and empties
        # the request's query cache, which the engine then refills. Uncached
        # so a second take in one request really takes the lock.
        ActiveRecord::Base.uncached do
          ActiveRecord::Base.connection.select_value("SELECT pg_advisory_xact_lock(hashtextextended(#{name}, 0))")
        end
        block.call
      end
    end
    private_class_method :single_flight
  end
end
