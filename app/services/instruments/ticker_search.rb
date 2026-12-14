# typed: strict

module Instruments
  # On-demand ticker discovery for the market page: asks a provider's symbol
  # search for tickers this household doesn't track yet (the page's local
  # filter already surfaces the ones it does).
  #
  # Equities, ETFs and mutual funds come from Tiingo when it is configured —
  # it is the provider that prices them — with Alpha Vantage as the fallback
  # (and as the only source when Tiingo isn't set up). Crypto comes from
  # CoinGecko, which needs no key.
  #
  # The answer carries a status, because "nothing matched" and "nothing could
  # be asked" look identical as an empty list and are not the same thing to
  # the person typing:
  #
  #   ok            — the providers answered
  #   unconfigured  — no equity search provider has a key
  #   rate_limited  — every provider that could answer is out of allowance
  #   error         — a provider failed
  #
  # Results are cached briefly: symbol search is global market data and every
  # provider meters it.
  class TickerSearch
    extend T::Sig

    # Provider type → instrument class. Types outside this map (currencies,
    # indices) aren't trackable through the watch flow and are dropped.
    CLASS_MAP = T.let({
      "Equity"      => InstrumentClass::Equity,
      "Stock"       => InstrumentClass::Equity,
      "ETF"         => InstrumentClass::Etf,
      "Mutual Fund" => InstrumentClass::MutualFund,
      "Crypto"      => InstrumentClass::Crypto
    }.freeze, T::Hash[String, InstrumentClass])

    CACHE_TTL   = T.let(10.minutes, ActiveSupport::Duration)
    MAX_RESULTS = 8
    MAX_CRYPTO  = 3

    Result = Struct.new(:results, :status, keyword_init: true)
    Lookup = Struct.new(:match, :status, keyword_init: true)

    class Unconfigured < StandardError; end

    sig { params(query: String).returns(Result) }
    def call(query)
      q = query.to_s.strip
      return Result.new(results: [], status: "ok") if q.empty?

      matches, status = search(q)
      known = tracked_keys(matches)

      # Providers interleave foreign listings (NVD.DEX, NVDA34.SAO) and
      # loosely-related tickers with the primary one — rank exact-symbol and
      # US-market matches ahead of them rather than trusting provider order.
      q_up = q.upcase
      results = matches
        .reject { |m| known.include?([ m[:ticker], m[:instrument_class] == InstrumentClass::Crypto ]) }
        .sort_by.with_index { |m, i|
          [ m[:ticker] == q_up ? 0 : 1,
            m[:instrument_class] == InstrumentClass::Crypto ? 1 : 0,
            [ nil, "United States" ].include?(m[:region]) ? 0 : 1,
            -m[:match_score].to_f, i ]
        }
        .first(MAX_RESULTS)
      Result.new(results: results, status: status)
    end

    # The provider's record for exactly this ticker, for validating a
    # hand-typed symbol before a Security row is created for it. status is
    # "ok" only when a provider actually answered — a nil match under any
    # other status means "couldn't check", not "doesn't exist".
    sig { params(ticker: String).returns(Lookup) }
    def lookup(ticker)
      symbol = ticker.to_s.strip.upcase
      matches, status = equity_matches(symbol)
      Lookup.new(match: matches.find { |m| m[:ticker] == symbol }, status: status)
    end

    private

    # [matches, status]. Each match: { ticker:, name:, security_type:,
    # region:, currency:, match_score:, instrument_class: }.
    sig { params(query: String).returns([ T::Array[T::Hash[Symbol, T.untyped]], String ]) }
    def search(query)
      equities, status = equity_matches(query)
      [ equities + crypto_matches(query), status ]
    end

    sig { params(query: String).returns([ T::Array[T::Hash[Symbol, T.untyped]], String ]) }
    def equity_matches(query)
      providers = []
      providers << :tiingo if ::Tiingo.configured?
      providers << :alpha_vantage if ::AlphaVantage.configured?
      return [ [], "unconfigured" ] if providers.empty?

      status = "error"
      providers.each do |provider|
        # Only answers are cached: a refusal must not stick for ten minutes.
        raw = Rails.cache.fetch("ticker_search:v2:#{provider}:#{query.downcase}", expires_in: CACHE_TTL) do
          provider == :tiingo ? tiingo_search(query) : alpha_vantage_search(query)
        end
        return [ normalize(raw), "ok" ]
      rescue ::Tiingo::RateLimitError, ::AlphaVantage::RateLimitError => e
        status = "rate_limited"
        Rails.logger.warn("[TickerSearch] #{provider} rate limited for #{query.inspect}: #{e.message}")
      rescue ::Tiingo::Error, ::AlphaVantage::Error => e
        Rails.logger.warn("[TickerSearch] #{provider} search failed for #{query.inspect}: #{e.message}")
      end
      [ [], status ]
    end

    sig { params(query: String).returns(T::Array[T::Hash[Symbol, T.untyped]]) }
    def tiingo_search(query)
      ::Tiingo::Client.new.symbol_search(query)
                      .select { |m| m[:active] }
                      .map { |m| m.slice(:ticker, :name, :security_type).merge(region: nil, currency: nil, match_score: 0.0) }
    end

    sig { params(query: String).returns(T::Array[T::Hash[Symbol, T.untyped]]) }
    def alpha_vantage_search(query)
      ::AlphaVantage::Client.new.symbol_search(query)
    end

    # Best effort: a CoinGecko refusal just means no crypto rows this time.
    # Symbols collide across coins; the best-ranked coin keeps the symbol.
    sig { params(query: String).returns(T::Array[T::Hash[Symbol, T.untyped]]) }
    def crypto_matches(query)
      return [] if query.length < 2

      coins = Rails.cache.fetch("ticker_search:v2:coin_gecko:#{query.downcase}", expires_in: CACHE_TTL) do
        ::CoinGecko::Client.new.search_coins(query)
      end
      ranked = coins.select { |coin| coin[:symbol].present? && coin[:rank] }
                    .sort_by { |coin| coin[:rank] }
                    .uniq { |coin| coin[:symbol] }
                    .first(MAX_CRYPTO)
      normalize(ranked.map { |coin|
        { ticker: coin[:symbol], name: coin[:name], security_type: "Crypto", region: nil, currency: "USD", match_score: 0.0 }
      })
    rescue ::CoinGecko::Client::Error => e
      Rails.logger.warn("[TickerSearch] coin_gecko search failed for #{query.inspect}: #{e.message}")
      []
    end

    sig { params(matches: T::Array[T::Hash[Symbol, T.untyped]]).returns(T::Array[T::Hash[Symbol, T.untyped]]) }
    def normalize(matches)
      matches.filter_map do |m|
        m = m.symbolize_keys
        klass = CLASS_MAP[m[:security_type].to_s]
        next if m[:ticker].blank? || klass.nil?

        m.merge(ticker: m[:ticker].to_s.upcase, name: m[:name].to_s, match_score: m[:match_score].to_f,
                instrument_class: klass)
      end
    end

    # (ticker, crypto?) pairs this household already has in its market list —
    # those show up through the page's local filter. Crypto is told apart
    # because it is keyed on its own symbol scheme (SOL the coin and SOL the
    # stock are two instruments); every other class shares the ticker.
    # Scoped to the household: a ticker only another household tracks is
    # still new to this one, and dropping it left it findable nowhere.
    sig { params(matches: T::Array[T::Hash[Symbol, T.untyped]]).returns(T::Set[[ String, T::Boolean ]]) }
    def tracked_keys(matches)
      tickers = matches.map { |m| m[:ticker] }.uniq
      return Set.new if tickers.empty?

      Security.tracked_by_household.where(ticker: tickers).to_set do |security|
        [ security.ticker.to_s.upcase, security.instrument_class == InstrumentClass::Crypto ]
      end
    end
  end
end
