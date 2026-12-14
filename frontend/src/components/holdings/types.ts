import type { ConditionField } from "@/fog-ui/fog/table-engine";

// ── Public types ─────────────────────────────────────────────────────────────

export interface HoldingRow {
  id: string;
  /** The security this row rolls up to — the key labels are stored against. */
  security_id: string;
  ticker: string | null;
  name: string | null;
  cusip: string | null;
  /** Household-assigned display name; wins over ticker and name when set. */
  label: string | null;
  quantity: number;
  price: number;
  market_value: number;
  cost_basis: number | null;
  unrealized_gl: number;
  unrealized_gl_pct: number;
  asset_class: string | null;
  est_annual_income: number | null;
  dividend_yield: number | null;
  as_of_date: string | null;
}

/** The three identities every security-level row carries, in preference order. */
export interface LabelledSecurity {
  label: string | null;
  ticker: string | null;
  name: string | null;
}

/** Label wins, then ticker, then the custodian description. */
export function holdingDisplayName(h: LabelledSecurity): string | null {
  return h.label?.trim() || h.ticker || h.name || null;
}

/** The secondary line: whatever identity the primary line didn't already use. */
export function holdingSubtitle(h: LabelledSecurity): string | null {
  const primary = holdingDisplayName(h);
  if (h.label?.trim()) return [h.ticker, h.name].filter(Boolean).join(" · ") || null;
  return h.name && h.name !== primary ? h.name : null;
}

/** The holding's own page. Keyed by ticker when there is one, else by the
 *  security's id — private funds, bonds and other unlisted instruments have
 *  no ticker. Null only for a row with neither. */
export function holdingHref(h: { ticker: string | null; security_id: string }): string | null {
  const key = h.ticker || h.security_id;
  return key ? `/holdings/${encodeURIComponent(key)}` : null;
}

export type HoldingColumn =
  | "ticker"
  | "quantity"
  | "price"
  | "market_value"
  | "cost_basis"
  | "unrealized_gl"
  | "unrealized_gl_pct"
  | "est_annual_income"
  | "dividend_yield"
  | "asset_class";

// ── Constants ─────────────────────────────────────────────────────────────────

export const COLUMN_LABELS: Record<HoldingColumn, string> = {
  ticker:            "Ticker",
  quantity:          "Quantity",
  price:             "Price",
  market_value:      "Market Value",
  cost_basis:        "Cost Basis",
  unrealized_gl:     "Unrealized G/L",
  unrealized_gl_pct: "G/L %",
  est_annual_income: "Est. Annual Income",
  dividend_yield:    "Yield",
  asset_class:       "Asset Class",
};

export type SortField = HoldingColumn;
export type SortDir = "asc" | "desc";
export type GroupBy = "none" | "asset_class";

export const ALL_HOLDING_COLUMNS: HoldingColumn[] = [
  "ticker", "quantity", "price", "market_value", "cost_basis",
  "unrealized_gl", "unrealized_gl_pct", "est_annual_income", "dividend_yield", "asset_class",
];

/**
 * What the holdings table filters on: the figures ("is empty" is a missing
 * one) and the asset class, a choice of the classes the rows hold.
 */
export function holdingFields(holdings: readonly HoldingRow[]): ConditionField<HoldingRow>[] {
  const classes = [...new Set(holdings.map((h) => h.asset_class).filter((c): c is string => Boolean(c)))].sort();
  return [
    { key: "market_value", label: "Market Value", kind: "number", value: (h) => h.market_value },
    { key: "unrealized_gl", label: "Unrealized G/L", kind: "number", value: (h) => h.unrealized_gl },
    { key: "unrealized_gl_pct", label: "G/L %", kind: "number", value: (h) => h.unrealized_gl_pct },
    { key: "quantity", label: "Quantity", kind: "number", value: (h) => h.quantity },
    { key: "asset_class", label: "Asset Class", kind: "choice", value: (h) => h.asset_class ?? "", options: classes.map((c) => ({ value: c, label: c })) },
  ];
}
