// ── Market-data formatting helpers ────────────────────────────────────────────

import type { InstrumentClass, PriceSource } from "@/api/types";

const CLASS_LABELS: Record<InstrumentClass, string> = {
  equity: "Equity",
  etf: "ETF",
  mutual_fund: "Fund",
  bond: "Bond",
  cash_equivalent: "Cash",
  crypto: "Crypto",
  commodity: "Commodity",
  option: "Option",
  fx: "FX",
  real_asset: "Real asset",
  other: "Other",
};

export function instrumentClassLabel(instrumentClass: InstrumentClass): string {
  return CLASS_LABELS[instrumentClass] ?? instrumentClass;
}

const SOURCE_LABELS: Record<PriceSource, string> = {
  coin_market_cap: "CoinMarketCap",
  alpha_vantage: "Alpha Vantage",
  coin_gecko: "CoinGecko",
  tiingo: "Tiingo",
  eod: "End-of-day feed",
  legacy: "Legacy price history",
  custodian: "Custodian-reported",
};

export function priceSourceLabel(source: string): string {
  return SOURCE_LABELS[source as PriceSource] ?? source.replace(/_/g, " ");
}

export interface StalenessPrice {
  date: string;
  source?: PriceSource;
  age_days?: number;
}

/** Whole days since the price was observed; falls back to the price date when
 *  the payload doesn't carry age_days (the security show endpoint). */
export function priceAgeDays(price: StalenessPrice): number {
  if (price.age_days != null) return price.age_days;
  return Math.max(0, Math.floor((Date.now() - parseDay(price.date).getTime()) / 86_400_000));
}

/** Local-midnight Date for a YYYY-MM-DD string (new Date("2026-07-01") is UTC
 *  and lands on the previous day west of Greenwich). */
function parseDay(date: string): Date {
  const [y, m, d] = date.slice(0, 10).split("-").map(Number);
  return new Date(y, m - 1, d);
}

/** Trading sessions (weekdays) a price dated `price.date` has missed. "Today"
 *  is the server's — the price date plus age_days — when the payload carries
 *  it, so a browser in another time zone agrees with the backend. */
export function priceSessionsMissed(price: StalenessPrice): number {
  const from = parseDay(price.date);
  const today = new Date(from);
  today.setDate(today.getDate() + priceAgeDays(price));
  let sessions = 0;
  for (const day = new Date(from); day < today;) {
    day.setDate(day.getDate() + 1);
    if (day.getDay() !== 0 && day.getDay() !== 6) sessions += 1;
  }
  return sessions;
}

/**
 * Whether a price is behind. An exchange-traded price is stale once it has
 * missed two sessions: the latest close is normally one session back until
 * today's is published, and weekends and single holidays add calendar days
 * without adding sessions. Crypto trades every day, so two calendar days is
 * already behind.
 */
export function priceIsStale(price: StalenessPrice, instrumentClass?: InstrumentClass): boolean {
  if (instrumentClass === "crypto") return priceAgeDays(price) >= 2;
  return priceSessionsMissed(price) >= 2;
}
