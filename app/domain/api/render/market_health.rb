# typed: strict

module Api
  module Render
    # Price-feed health for Settings → Market: how fresh this household's
    # tracked instruments are, which ones a provider can't price (and why),
    # and how much of each provider's allowance is spent. The scheduler
    # already records all of it per link; nothing showed it.
    class MarketHealth < Api::Render::Base
      extend T::Sig

      PROBLEM_LIMIT = 50

      sig { returns(T::Hash[Symbol, T.untyped]) }
      def show
        tracked = ::MarketData::Universe.new.tracked
        ids     = tracked.map(&:id)
        links   = ::InstrumentDataLink.where(security_id: ids, capability: ::MarketData::Capability::Candles)
                                      .index_by(&:security_id)
        latest  = ::MarketData::PriceSeries.latest_provider_candle_dates(ids)
        now     = Time.current

        priceable = tracked.select { |security| links.key?(security.id) }
        problems  = priceable.filter_map { |security| problem(security, links[security.id], latest[security.id]) }
        due       = priceable.count { |security|
          link = links[security.id]
          !link.disabled? && ::MarketData::Scheduler.due?(security, latest[security.id], now: now)
        }

        {
          instruments: {
            tracked:   tracked.size,
            priced:    priceable.size,
            up_to_date: priceable.size - due - problems.count { |p| p[:disabled] },
            due:       due,
            failing:   problems.count { |p| !p[:disabled] },
            disabled:  problems.count { |p| p[:disabled] }
          },
          last_synced_at: tracked.filter_map(&:last_synced_at).max&.iso8601,
          providers: providers,
          problems:  problems.first(PROBLEM_LIMIT)
        }
      end

      private

      sig do
        params(security: ::Security, link: ::InstrumentDataLink, latest: T.nilable(Date))
          .returns(T.nilable(T::Hash[Symbol, T.untyped]))
      end
      def problem(security, link, latest)
        return nil unless link.disabled? || link.consecutive_failures.positive?

        {
          id:                   security.id,
          param:                security.to_param,
          ticker:               security.ticker,
          name:                 security.display_name,
          instrument_class:     security.instrument_class,
          provider:             T.unsafe(link).provider.serialize,
          disabled:             link.disabled?,
          consecutive_failures: link.consecutive_failures,
          last_error:           link.last_error,
          last_attempt_at:      link.last_attempt_at&.iso8601,
          last_success_at:      link.last_success_at&.iso8601,
          latest_price_date:    latest&.to_s
        }
      end

      sig { returns(T::Array[T::Hash[Symbol, T.untyped]]) }
      def providers
        usage = ::MarketData::Quota.usage.index_by { |row| row[:provider] }
        ::MarketData::Provider.values.map do |provider|
          row = usage[provider.serialize] || {}
          {
            provider:      provider.serialize,
            configured:    ::MarketData::Router.available?(provider),
            windows:       row[:windows] || [],
            blocked_until: row[:blocked_until]
          }
        end
      end
    end
  end
end
