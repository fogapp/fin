# typed: strict

module MarketData
  # One request ledger per provider, shared by everything that calls it: the
  # hourly candle sync, quote polling, on-demand refreshes, the cross-check
  # and ticker search all draw on the same allowance, and used to find out
  # about each other only through a 429.
  #
  # Two mechanisms, deliberately different in authority:
  #
  # - Counters (requests this hour / this day) are our own estimate. They
  #   only ever *hold back background work* — a sweep leaves a reserve for
  #   interactive calls. They never refuse a request, because the configured
  #   limit may be wrong for the plan the key is on.
  # - A block is the provider's own word: it answered 429, so nothing calls
  #   it again until the window it named has passed. The client raises its
  #   rate-limit error locally instead of spending another request to be
  #   told the same thing.
  #
  # Defaults are the free tiers; a paid plan raises them with
  # TIINGO_REQUESTS_PER_HOUR, TIINGO_REQUESTS_PER_DAY and
  # ALPHA_VANTAGE_REQUESTS_PER_DAY.
  module Quota
    extend T::Sig

    UNLIMITED = 1_000_000

    WINDOWS = T.let({ hour: 1.hour, day: 1.day }.freeze, T::Hash[Symbol, ActiveSupport::Duration])

    # How long a 429 keeps a provider quiet when its window isn't known more
    # precisely: to the top of the hour for hourly allowances, briefly for
    # per-minute throttles.
    DEFAULT_BLOCK = T.let({
      Provider::Tiingo => :until_next_hour,
      Provider::AlphaVantage => 1.hour,
      Provider::CoinGecko => 90.seconds,
      Provider::CoinMarketCap => 5.minutes
    }.freeze, T::Hash[Provider, T.untyped])

    class << self
      extend T::Sig

      sig { returns(T.untyped) }
      def store
        @store ||= T.let(nil, T.untyped)
        @store || Rails.cache
      end

      # Specs swap in a MemoryStore — the test environment's cache is a null store.
      sig { params(store: T.untyped).void }
      attr_writer :store

      sig { params(provider: Provider).returns(T::Hash[Symbol, Integer]) }
      def limits(provider)
        case provider
        when Provider::Tiingo
          { hour: env_limit("TIINGO_REQUESTS_PER_HOUR", 50), day: env_limit("TIINGO_REQUESTS_PER_DAY", 1000) }
        when Provider::AlphaVantage
          { day: env_limit("ALPHA_VANTAGE_REQUESTS_PER_DAY", 25) }
        else
          {}
        end
      end

      # Count one outbound request.
      sig { params(provider: Provider, now: T.any(Time, ActiveSupport::TimeWithZone)).void }
      def record(provider, now: Time.current)
        limits(provider).each_key do |window|
          key = counter_key(provider, window, now)
          store.write(key, store.read(key).to_i + 1, expires_in: WINDOWS.fetch(window) + 5.minutes)
        end
      end

      sig { params(provider: Provider, window: Symbol, now: T.any(Time, ActiveSupport::TimeWithZone)).returns(Integer) }
      def used(provider, window, now: Time.current)
        store.read(counter_key(provider, window, now)).to_i
      end

      # Requests our own count says are left in the tightest window; zero
      # while the provider has us blocked.
      sig { params(provider: Provider, now: T.any(Time, ActiveSupport::TimeWithZone)).returns(Integer) }
      def remaining(provider, now: Time.current)
        return 0 if blocked?(provider, now: now)

        left = limits(provider).map { |window, limit| limit - used(provider, window, now: now) }
        [ left.min || UNLIMITED, 0 ].max
      end

      # What a background sweep may spend: remaining, less a reserve kept
      # back for interactive calls.
      sig { params(provider: Provider, reserve: Integer, now: T.any(Time, ActiveSupport::TimeWithZone)).returns(Integer) }
      def available(provider, reserve: 0, now: Time.current)
        [ remaining(provider, now: now) - reserve, 0 ].max
      end

      # The provider said 429. `duration` overrides the provider's default window.
      sig do
        params(provider: Provider, duration: T.nilable(ActiveSupport::Duration),
               now: T.any(Time, ActiveSupport::TimeWithZone)).returns(Time)
      end
      def block!(provider, duration: nil, now: Time.current)
        length = duration || DEFAULT_BLOCK.fetch(provider)
        until_time = length == :until_next_hour ? now.utc.beginning_of_hour + 1.hour + 1.minute : now.utc + length
        store.write(block_key(provider), until_time.to_i, expires_in: (until_time - now.utc).seconds + 1.minute)
        until_time
      end

      sig { params(provider: Provider, now: T.any(Time, ActiveSupport::TimeWithZone)).returns(T.nilable(Time)) }
      def blocked_until(provider, now: Time.current)
        stamp = store.read(block_key(provider)).to_i
        stamp > now.to_i ? Time.at(stamp).utc : nil
      end

      sig { params(provider: Provider, now: T.any(Time, ActiveSupport::TimeWithZone)).returns(T::Boolean) }
      def blocked?(provider, now: Time.current)
        !blocked_until(provider, now: now).nil?
      end

      sig { params(provider: Provider).void }
      def unblock!(provider)
        store.delete(block_key(provider))
      end

      # Per-provider usage for the settings health panel.
      sig { params(now: T.any(Time, ActiveSupport::TimeWithZone)).returns(T::Array[T::Hash[Symbol, T.untyped]]) }
      def usage(now: Time.current)
        Provider.values.filter_map do |provider|
          windows = limits(provider)
          blocked = blocked_until(provider, now: now)
          next if windows.empty? && blocked.nil?

          { provider: provider.serialize,
            windows: windows.map { |window, limit| { window: window.to_s, used: used(provider, window, now: now), limit: limit } },
            blocked_until: blocked&.iso8601 }
        end
      end

      private

      sig { params(name: String, default: Integer).returns(Integer) }
      def env_limit(name, default)
        value = ENV[name].to_i
        value.positive? ? value : default
      end

      sig { params(provider: Provider, window: Symbol, now: T.any(Time, ActiveSupport::TimeWithZone)).returns(String) }
      def counter_key(provider, window, now)
        bucket = window == :hour ? now.utc.strftime("%Y%m%d%H") : now.utc.strftime("%Y%m%d")
        "market_data:quota:#{provider.serialize}:#{window}:#{bucket}"
      end

      sig { params(provider: Provider).returns(String) }
      def block_key(provider)
        "market_data:quota:#{provider.serialize}:blocked_until"
      end
    end
  end
end
