# typed: strict

module Tiingo
  class Client
    extend T::Sig

    BASE_URL = T.let("https://api.tiingo.com".freeze, String)

    # Tiingo writes share classes with a hyphen where brokers use a dot or a
    # slash: BRK.B and BRK/B are both "brk-b" there.
    sig { params(ticker: String).returns(String) }
    def self.symbol(ticker)
      ticker.strip.downcase.tr("./", "--")
    end

    # The reverse, for symbols Tiingo hands us (search results, quotes).
    sig { params(symbol: String).returns(String) }
    def self.ticker(symbol)
      symbol.strip.upcase.tr("-", ".")
    end

    sig { params(api_key: T.nilable(String)).void }
    def initialize(api_key: nil)
      key = api_key || Tiingo.api_key
      raise MissingKeyError, "Tiingo API key is not configured" if key.blank?
      @api_key = T.let(key, String)
    end

    # Authenticated no-op probe for the Settings test-connection button —
    # costs no symbol quota.
    sig { returns(T::Boolean) }
    def test_connection
      raw = get("/api/test")
      raw.is_a?(Hash) && raw["message"].to_s.include?("success")
    end

    # Split/dividend-adjusted daily series for equities/ETFs/mutual funds.
    # Returns rows shaped like AlphaVantage::Client#daily_time_series_adjusted
    # so provider code stays interchangeable: { date:, open:, high:, low:,
    # close:, adjusted_close:, volume:, dividend_amount:, split_coefficient: }.
    sig { params(symbol: String, start_date: T.nilable(Date)).returns(T::Array[T::Hash[Symbol, T.untyped]]) }
    def daily_prices(symbol, start_date: nil)
      params = {}
      params[:startDate] = start_date.iso8601 if start_date
      raw = get("/tiingo/daily/#{self.class.symbol(symbol)}/prices", params)
      raise Error, "Unexpected Tiingo response for #{symbol}: #{raw.inspect[0, 200]}" unless raw.is_a?(Array)

      raw.map do |row|
        {
          date:              Date.parse(row.fetch("date")),
          open:              decimal(row["open"]),
          high:              decimal(row["high"]),
          low:               decimal(row["low"]),
          close:             decimal(row["close"]),
          adjusted_close:    decimal(row["adjClose"]),
          volume:            row["volume"].to_i,
          dividend_amount:   decimal(row["divCash"]),
          split_coefficient: decimal(row["splitFactor"])
        }
      end
    end

    # Daily OHLCV for a crypto pair (e.g. "btcusd"). Crypto has no corporate
    # actions, so close doubles as adjusted_close.
    sig { params(pair: String, start_date: T.nilable(Date)).returns(T::Array[T::Hash[Symbol, T.untyped]]) }
    def crypto_prices(pair, start_date: nil)
      crypto_prices_batch([ pair ], start_date: start_date).fetch(pair.downcase, [])
    end

    # Daily OHLCV for many pairs in one request: { "btcusd" => [rows] }. A
    # pair Tiingo doesn't carry is simply absent from the answer.
    sig do
      params(pairs: T::Array[String], start_date: T.nilable(Date))
        .returns(T::Hash[String, T::Array[T::Hash[Symbol, T.untyped]]])
    end
    def crypto_prices_batch(pairs, start_date: nil)
      params = { tickers: pairs.map(&:downcase).join(","), resampleFreq: "1day" }
      params[:startDate] = start_date.iso8601 if start_date
      raw = get("/tiingo/crypto/prices", params)
      raise Error, "Unexpected Tiingo crypto response: #{raw.inspect[0, 200]}" unless raw.is_a?(Array)

      raw.each_with_object({}) do |entry, out|
        rows = entry["priceData"]
        next unless entry["ticker"].present? && rows.is_a?(Array)

        out[entry["ticker"].to_s.downcase] = rows.map do |row|
          {
            date:   Date.parse(row.fetch("date")),
            open:   decimal(row["open"]),
            high:   decimal(row["high"]),
            low:    decimal(row["low"]),
            close:  decimal(row["close"]),
            volume: row["volume"].to_i
          }
        end
      end
    end

    # Last price for many exchange-traded tickers in one request, from the
    # IEX feed: [{ ticker:, price:, prev_close:, as_of: }]. Tickers IEX
    # doesn't quote (mutual funds) are absent. `tngoLast` and `prevClose`
    # come without an IEX entitlement; `last` is used when present.
    sig { params(tickers: T::Array[String]).returns(T::Array[T::Hash[Symbol, T.untyped]]) }
    def iex_quotes(tickers)
      return [] if tickers.empty?

      raw = get("/iex/", { tickers: tickers.map { |ticker| self.class.symbol(ticker) }.join(",") })
      raise Error, "Unexpected Tiingo IEX response: #{raw.inspect[0, 200]}" unless raw.is_a?(Array)

      raw.filter_map do |row|
        price = decimal(row["tngoLast"] || row["last"])
        next if row["ticker"].blank? || price.nil?

        stamp = row["timestamp"] || row["lastSaleTimestamp"]
        {
          ticker:     self.class.ticker(row["ticker"].to_s),
          price:      price,
          prev_close: decimal(row["prevClose"]),
          as_of:      stamp.present? ? Time.zone.parse(stamp.to_s) : nil
        }
      end
    end

    # Symbol search over equities, ETFs and mutual funds. Returns
    # [{ ticker:, name:, security_type:, active: }], in Tiingo's order.
    sig { params(query: String).returns(T::Array[T::Hash[Symbol, T.untyped]]) }
    def symbol_search(query)
      raw = get("/tiingo/utilities/search", { query: query })
      raise Error, "Unexpected Tiingo search response: #{raw.inspect[0, 200]}" unless raw.is_a?(Array)

      raw.filter_map do |row|
        next if row["ticker"].blank?

        {
          ticker:        self.class.ticker(row["ticker"].to_s),
          name:          row["name"].to_s,
          security_type: row["assetType"].to_s,
          active:        row["isActive"] != false
        }
      end
    end

    private

    sig { params(value: T.untyped).returns(T.nilable(BigDecimal)) }
    def decimal(value)
      value.nil? ? nil : BigDecimal(value.to_s)
    end

    PROVIDER = T.let(MarketData::Provider::Tiingo, MarketData::Provider)

    sig { params(path: String, params: T::Hash[Symbol, T.untyped]).returns(T.untyped) }
    def get(path, params = {})
      # Tiingo already said 429 for this window: don't spend a request to hear it again.
      if (blocked_until = MarketData::Quota.blocked_until(PROVIDER))
        raise RateLimitError, "Tiingo rate limited until #{blocked_until.iso8601}"
      end

      uri = URI("#{BASE_URL}#{path}")
      uri.query = URI.encode_www_form(params) if params.any?
      MarketData::Quota.record(PROVIDER)
      # Tiingo explains auth failures in "detail" ("Invalid token.").
      HttpJson.request(:get, uri, error: Error, rate_limit_error: RateLimitError, label: "Tiingo HTTP",
                                  headers: { "Authorization" => "Token #{@api_key}", "Content-Type" => "application/json" },
                                  detail: ->(response) { response.json_object["detail"] })
    rescue RateLimitError
      MarketData::Quota.block!(PROVIDER) unless MarketData::Quota.blocked?(PROVIDER)
      raise
    rescue Error => e
      raise NotFoundError, e.message if e.instance_of?(Error) && e.message.start_with?("Tiingo HTTP 404")

      raise
    end
  end
end
