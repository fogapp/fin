# typed: strict

module MarketData
  # A value that changes whenever stored prices do. Market payloads are
  # cached under the household's DataVersion, which a price sync never
  # touches (it writes shared market data with upserts, no callbacks), so a
  # just-finished refresh used to sit behind the old payload for the cache's
  # full TTL. Folding this into the cache key makes the next request after a
  # sync or a quote poll a miss.
  module Version
    extend T::Sig

    sig { returns(Integer) }
    def self.current
      [ Security.unscoped.maximum(:last_synced_at), InstrumentQuote.maximum(:updated_at) ].compact.max.to_i
    end
  end
end
