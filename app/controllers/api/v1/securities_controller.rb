# typed: true

module Api
  module V1
    class SecuritiesController < BaseController
      renders_with Api::Render::Security

      # Every cached market payload is keyed on MarketData::Version as well
      # as the household's data version, so a price sync or quote poll shows
      # up on the next request instead of after the cache's TTL.
      def index
        render_cached("market:#{market_version}") { renderer.index }
      end

      def show
        # Same per-id key pattern as market_candles below; `from` windows the
        # price chart.
        render_cached("market_show:#{market_version}:#{params[:id].to_s.upcase}", params: [ :from ]) do
          renderer.show
        end
      end

      # OHLCV history + corporate actions for the advanced chart. Global
      # data, but keyed per household like every cached endpoint — the TTL
      # bounds staleness from provider syncs (which bypass callbacks).
      def candles
        render_cached("market_candles:#{market_version}:#{params[:id].to_s.upcase}", params: [ :range ]) do
          renderer.candles
        end
      end

      # The household's holding over its life: value, net contributions,
      # change in value and income, day by day. Prices move the value line,
      # so the key carries the market version as well as the household's. v2:
      # the payload gained fields the page reads, so a body cached before a
      # deploy must not be served (or 304'd) to it.
      def holding
        render_cached("market_holding:v2:#{market_version}:#{params[:id].to_s.upcase}") do
          renderer.holding
        end
      end

      # Market overview: benchmark indices, movers among tracked
      # instruments, aggregated news.
      def summary
        render_cached("market_summary:#{market_version}") do
          Api::Render::MarketSummary.new(params: params).show
        end
      end

      # Price-feed health for Settings → Market.
      def health
        render json: Api::Render::MarketHealth.new(params: params).show
      end

      # Instrument classes addable through watch/search. The resolver keys
      # crypto on crypto_symbol and everything else on ticker, so a crypto
      # watch can never adopt or duplicate an equity sharing its symbol.
      WATCHABLE_CLASSES = [
        Instruments::InstrumentClass::Equity,
        Instruments::InstrumentClass::Etf,
        Instruments::InstrumentClass::MutualFund,
        Instruments::InstrumentClass::Crypto
      ].freeze

      def search
        found = Instruments::TickerSearch.new.call(params[:q].to_s)
        render json: { results: found.results, status: found.status }
      end

      def watch
        ticker   = params.require(:ticker).to_s.upcase.strip
        # Deliberately not enum_param: an unrecognized class falls back to
        # equity (the historical contract) instead of 422ing the watch.
        klass    = Instruments::InstrumentClass.try_deserialize(params[:instrument_class].to_s)
        klass    = nil unless klass && WATCHABLE_CLASSES.include?(klass)
        name     = params[:name].to_s.strip.presence

        # A symbol nobody here tracks yet, typed by hand: check it exists
        # before creating a Security for it. A typo used to become a watched
        # instrument that failed against the provider every night. When no
        # provider can answer (none configured, out of allowance) the watch
        # goes through unchecked — the link's own health tracking covers it.
        if klass.nil? && !Security.exists?(ticker: ticker)
          found = Instruments::TickerSearch.new.lookup(ticker)
          if found.status == "ok" && found.match.nil?
            return render json: { error: "No stock, ETF or fund found for #{ticker}" }, status: :unprocessable_content
          end

          if found.match
            klass = found.match[:instrument_class]
            name ||= found.match[:name].presence
          end
        end
        klass ||= Instruments::InstrumentClass::Equity

        security = Instruments::Resolver.resolve!(
          instrument_class: klass, ticker: ticker, name: name || ticker
        )
        SecurityWatch.find_or_create_by!(security: security, household: Current.household)

        # Fetch prices in the background through the instrument's candle
        # provider — new securities get full history, existing ones the
        # compact top-up. The company overview still comes from Alpha Vantage.
        if MarketData::Router.available_for?(security, MarketData::Capability::Candles)
          SyncSecurityPricesJob.perform_later(security.id)
        end
        if ::AlphaVantage.configured? && security.overview.blank? && klass != Instruments::InstrumentClass::Crypto
          SyncSecurityOverviewJob.perform_later(security.id)
        end

        render json: { id: security.id, ticker: security.ticker, name: security.name, watched: true, syncing: true }
      end

      def unwatch
        security = Security.find_by_param!(params[:id])
        SecurityWatch.where(security: security, household: Current.household).destroy_all
        head :no_content
      end

      def news
        render json: Api::Render::Security.new(params: params).news
      end

      # The provider calls run in the background — same contract as watch,
      # whose "syncing" response the Market page already re-checks for. The
      # jobs own rate-limit retries, so the inline 429 path is gone.
      def refresh
        security = Security.find_by_param!(params[:id])
        prices_available = MarketData::Router.available_for?(security, MarketData::Capability::Candles)

        unless prices_available || ::AlphaVantage.configured?
          return render json: { error: "Market data provider not configured" }, status: :unprocessable_content
        end

        if prices_available
          # Someone asked for this instrument by hand: clear any backoff and
          # re-enable a link the scheduler gave up on.
          InstrumentDataLink.find_by(security_id: security.id, capability: MarketData::Capability::Candles)&.reset_health!
          SyncSecurityPricesJob.perform_later(security.id)
        end
        if ::AlphaVantage.configured? && security.security_type != Security::CRYPTO_TYPE
          if security.overview.nil? || T.must(T.must(security.overview).fetched_at) < 24.hours.ago
            SyncSecurityOverviewJob.perform_later(security.id)
          end
        end

        render json: { status: "syncing", ticker: security.ticker, syncing: true }
      end

      private

      def market_version
        @market_version ||= MarketData::Version.current
      end
    end
  end
end
