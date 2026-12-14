import { applyConditions, type Condition } from "@/fog-ui/fog/table-engine";
import type { FilterField } from "@/fog-ui/fog/table-filter-bar";
import type { InvestmentTransaction } from "@/api/types";

// The investment table's filters, as conditions on these fields.

const INV_TYPE_OPTIONS = ["Purchase", "Sale", "Dividend", "Foreign Dividend", "Interest", "Fees"].map((t) => ({ value: t, label: t }));

/** What a trade comes to: its amount, else its cost, else its income. */
export function txAmount(t: InvestmentTransaction): number {
  return t.amount_usd || t.cost_usd || t.income_usd || 0;
}

/**
 * What the investment table filters on. Account is a choice of the accounts
 * the rows hold; the amount compares its absolute value, as the cash table's.
 */
export function investmentFields(accounts: string[]): FilterField<InvestmentTransaction>[] {
  return [
    { key: "trade_date", label: "Date", kind: "date", value: (t) => t.trade_date, blank: false },
    { key: "transaction_type_category", label: "Type", kind: "choice", value: (t) => t.transaction_type_category, blank: false, options: INV_TYPE_OPTIONS },
    { key: "account_name", label: "Account", kind: "choice", value: (t) => t.account_name, blank: false, options: accounts.map((a) => ({ value: a, label: a })) },
    { key: "security_ticker", label: "Security", kind: "text", value: (t) => t.security_ticker, placeholder: "Ticker…" },
    { key: "amount", label: "Amount", kind: "number", value: (t) => Math.abs(txAmount(t)), blank: false },
  ];
}

/** The trades the conditions let through; the same array when there are none. */
export function applyInvestmentFilters(
  txns: InvestmentTransaction[],
  fields: readonly FilterField<InvestmentTransaction>[],
  conditions: readonly Condition[],
  matchAll: boolean,
): InvestmentTransaction[] {
  return conditions.length ? applyConditions(txns, fields, conditions, matchAll) : txns;
}
