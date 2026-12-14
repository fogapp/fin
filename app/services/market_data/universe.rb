# typed: strict

module MarketData
  # Which instruments are worth a provider request, and in what order.
  #
  #   benchmarks → watched → held (largest position first) → recently sold
  #
  # Benchmarks and the watchlist lead because they are few and are what the
  # Market page shows first; they used to queue behind every held instrument
  # and never got a request once a household held more than one run's budget.
  # Held instruments go largest position first, so wallet dust and airdropped
  # tokens that no provider prices wait at the back instead of crowding out
  # the holdings that move net worth.
  #
  # Reads follow Current.household: under a household it is that household's
  # universe; with none (the global jobs) HouseholdScoped's default scope is a
  # no-op and it is every household's.
  class Universe
    extend T::Sig

    # How far back a sold instrument still matters: valuation charts and
    # net-worth history reach about this far.
    RECENTLY_SOLD_WINDOW = T.let(2.years, ActiveSupport::Duration)

    sig { returns(T::Array[String]) }
    def benchmark_ids
      @benchmark_ids ||= T.let(
        Security.unscoped.where(ticker: MarketData::BENCHMARK_TICKERS)
                .where.not(instrument_class: Instruments::InstrumentClass::Crypto).ids,
        T.nilable(T::Array[String])
      )
    end

    sig { returns(T::Array[String]) }
    def watched_ids
      # Oldest watch first: a stable order, so what a tight budget reaches
      # doesn't shuffle from run to run.
      @watched_ids ||= T.let(SecurityWatch.order(:created_at, :id).pluck(:security_id).uniq - benchmark_ids,
                             T.nilable(T::Array[String]))
    end

    # Largest current position first; unvalued positions last.
    sig { returns(T::Array[String]) }
    def held_ids
      @held_ids ||= T.let(
        begin
          values = Positions::CurrentPositions.new.relation.group(:security_id).sum(:market_value)
          ordered = values.sort_by { |id, value| [ -value.to_f, id ] }.map(&:first)
          ordered - benchmark_ids - watched_ids
        end,
        T.nilable(T::Array[String])
      )
    end

    # Instruments traded within RECENTLY_SOLD_WINDOW that sit in no other
    # tier and have no provider history yet. Once a full sync lands they drop
    # out, so this tier costs each instrument one request.
    sig { returns(T::Array[String]) }
    def recently_sold_ids
      @recently_sold_ids ||= T.let(
        begin
          ids = InvestmentTransaction
            .joins(:transaction_type)
            .where(transaction_types: { category: Positions::Rebuild::POSITION_CATEGORIES })
            .where(trade_date: (Date.current - RECENTLY_SOLD_WINDOW)..)
            .where.not(security_id: nil)
            .distinct.pluck(:security_id) - tracked_ids
          if ids.any?
            ids -= Candle.daily.where(security_id: ids).where.not(source: CustodianPrices::SOURCE).distinct.pluck(:security_id)
            # A provider that answered with nothing (a delisted ticker) won't do
            # better tomorrow; don't spend a request on it every night.
            ids -= InstrumentDataLink.where(security_id: ids, capability: Capability::Candles)
                                     .where.not(last_success_at: nil).pluck(:security_id)
          end
          ids
        end,
        T.nilable(T::Array[String])
      )
    end

    # Everything shown with a live price: benchmarks, watchlist, holdings.
    sig { returns(T::Array[String]) }
    def tracked_ids
      benchmark_ids + watched_ids + held_ids
    end

    # Tracked securities in priority order.
    sig { returns(T::Array[Security]) }
    def tracked
      load_ordered(tracked_ids)
    end

    # Every tier in priority order, for the candle sync.
    sig { returns(T::Array[Security]) }
    def all
      load_ordered(tracked_ids + recently_sold_ids)
    end

    private

    sig { params(ids: T::Array[String]).returns(T::Array[Security]) }
    def load_ordered(ids)
      by_id = Security.unscoped.where(id: ids).with_ticker.index_by(&:id)
      ids.filter_map { |id| by_id[id] }
    end
  end
end
