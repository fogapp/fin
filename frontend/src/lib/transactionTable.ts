import { applyConditions, newCondition, type Condition, type ConditionOperator } from "@/fog-ui/fog/table-engine";
import type { FilterField } from "@/fog-ui/fog/table-filter-bar";
import type { CashTransaction } from "@/api/types";

/**
 * The pure filter / sort / group / search engine behind TransactionTable.
 *
 * It lives outside the component because it is the part with real behaviour —
 * operator semantics per field, group-aware sort ordering, multi-term search —
 * and testing it through the rendered table meant driving Radix menus to
 * exercise a comparison function. Everything here is a plain function of its
 * arguments; the component keeps the state and the markup.
 */

export type GroupByKey = string;
export type SortDir = "asc" | "desc";
/** A sort as Fin stores it (preferences, saved views): `{ field, dir }`. */
export interface SortOption { field: string; dir: SortDir }

/** The columns a transaction table can show. "tags" and "note" print under the description. */
export const ALL_COLUMNS = ["date", "description", "merchant", "category", "account", "amount", "type", "tags", "note"] as const;
export type ColumnKey = typeof ALL_COLUMNS[number];

export const COLUMN_LABELS: Record<ColumnKey, string> = {
  date: "Date", description: "Description", merchant: "Merchant",
  category: "Category", account: "Account", amount: "Amount",
  type: "Type", tags: "Tags", note: "Note",
};

export const SORT_FIELDS: { key: string; label: string }[] = [
  { key: "date", label: "Date" },
  { key: "amount", label: "Amount" },
  { key: "merchant", label: "Merchant" },
  { key: "category", label: "Category" },
  { key: "description", label: "Description" },
];

export const GROUP_OPTIONS: { value: GroupByKey; label: string }[] = [
  { value: "none", label: "None" },
  { value: "month", label: "Month" },
  { value: "merchant", label: "Merchant" },
  { value: "category", label: "Category" },
];

const TYPES = ["Sale", "Return", "Payment", "Debit", "Credit", "Account Transfer"];

/**
 * What the cash tables filter on, and each field's value on a row. Merchant,
 * category and account match by id; the amount compares its absolute value,
 * so the sign never flips the operator. The filter bar adds its pickers to
 * these (components/transactionFilterFields).
 */
export const CASH_CONDITION_FIELDS: FilterField<CashTransaction>[] = [
  { key: "merchant_id", label: "Merchant", kind: "choice", value: (t) => t.merchant_id ?? "" },
  { key: "category_id", label: "Category", kind: "choice", value: (t) => t.category_id ?? "" },
  { key: "account_id", label: "Account", kind: "choice", value: (t) => t.account_id ?? "" },
  { key: "transaction_date", label: "Date", kind: "date", value: (t) => t.transaction_date, blank: false },
  {
    key: "source", label: "Source", kind: "choice", value: (t) => t.source, blank: false,
    options: [{ value: "credit_card", label: "Credit card" }, { value: "bank", label: "Bank" }],
  },
  { key: "transaction_type", label: "Type", kind: "choice", value: (t) => t.transaction_type, blank: false, options: TYPES.map((t) => ({ value: t, label: t })) },
  { key: "amount", label: "Amount", kind: "number", value: (t) => Math.abs(t.amount), blank: false },
  { key: "description", label: "Description", kind: "text", value: (t) => t.description, placeholder: "Enter text…" },
  // Not offered for new filters (merchant_id is), but older saved views use it.
  { key: "merchant_name", label: "Merchant name", kind: "text", value: (t) => t.merchant_name, pickable: false },
];

/**
 * A condition from the wire (saved views, drill-down links, an old session's
 * filters, which carried `_key`): a fresh id, the rest as it came.
 */
export function toCondition({ field, operator, value }: { field: string; operator: string; value?: unknown }): Condition {
  return newCondition({ key: field, label: field, kind: "text" }, operator as ConditionOperator, String(value ?? ""));
}

/** A condition as the server takes it (saved views, the Office export): field, operator, value. */
export function toWire({ field, operator, value }: Condition): { field: string; operator: string; value: string } {
  return { field, operator, value };
}

/** The rows the conditions let through; the same array when there are none. */
export function applyFilters(
  txns: CashTransaction[],
  conditions: readonly Condition[],
  matchAll: boolean,
): CashTransaction[] {
  if (!conditions.length) return txns;
  return applyConditions(txns, CASH_CONDITION_FIELDS, conditions, matchAll);
}

/**
 * Counted payment legs (include_in_spend outflows — untracked-card proxies,
 * loan payments) stay visible even when transfers are hidden: they're part of
 * spend, so hiding them would hide counted money.
 */
export function applyTransferVisibility(
  txns: CashTransaction[],
  showTransfers: boolean,
): CashTransaction[] {
  if (showTransfers) return txns;
  return txns.filter((t) => !t.transfer_id || (t.transfer_include_in_spend && t.amount < 0));
}

/** Group key used while sorting (lowercased; ￿ sorts blanks last). */
export function sortGroupKey(tx: CashTransaction, groupBy: GroupByKey): string {
  if (groupBy === "month") return tx.transaction_date.slice(0, 7);
  if (groupBy === "merchant") return (tx.merchant_name ?? "￿").toLowerCase();
  if (groupBy === "category") return tx.category_name ? categoryPath(tx).toLowerCase() : "￿";
  return "";
}

/** Group key used for display rows. */
export function rowGroupKey(tx: CashTransaction, groupBy: GroupByKey): string {
  if (groupBy === "month") return tx.transaction_date.slice(0, 7);
  if (groupBy === "merchant") return tx.merchant_name ?? "No merchant";
  if (groupBy === "category") return tx.category_name ? categoryPath(tx) : "Uncategorized";
  return "";
}

/** "Parent › Child" — a bare subcategory name is ambiguous (Car › Gas vs Home › Gas). */
function categoryPath(tx: CashTransaction): string {
  return tx.category_parent_name ? `${tx.category_parent_name} › ${tx.category_name}` : tx.category_name ?? "";
}

function compare(a: CashTransaction, b: CashTransaction, s: SortOption): number {
  const mul = s.dir === "asc" ? 1 : -1;
  switch (s.field) {
    case "date": return mul * a.transaction_date.localeCompare(b.transaction_date);
    case "amount": return mul * (a.amount - b.amount);
    case "merchant": return mul * (a.merchant_name ?? "").localeCompare(b.merchant_name ?? "");
    case "category": return mul * (a.category_name ?? "").localeCompare(b.category_name ?? "");
    case "description": return mul * (a.description ?? "").localeCompare(b.description ?? "");
    default: return 0;
  }
}

/**
 * Sorts a copy. Group key wins over the sort fields so same-group rows stay
 * together; month groups additionally follow the date sort's direction, so
 * "date descending" puts the newest month first rather than sorting groups
 * ascending and rows descending inside them.
 */
export function sortTransactions(
  txns: CashTransaction[],
  {
    primarySort,
    secondarySort,
    groupBy,
  }: { primarySort: SortOption; secondarySort: SortOption | null; groupBy: GroupByKey },
): CashTransaction[] {
  return [...txns].sort((a, b) => {
    if (groupBy !== "none") {
      const gA = sortGroupKey(a, groupBy), gB = sortGroupKey(b, groupBy);
      if (gA !== gB) {
        const mul = groupBy === "month" && primarySort.field === "date"
          ? (primarySort.dir === "asc" ? 1 : -1)
          : 1;
        return gA < gB ? -mul : mul;
      }
    }
    const c1 = compare(a, b, primarySort);
    if (c1 !== 0) return c1;
    return secondarySort ? compare(a, b, secondarySort) : 0;
  });
}

/**
 * Every whitespace-separated term must appear somewhere in the row's text.
 * Order-preserving, so the caller can search a pre-sorted array and skip
 * re-sorting on every keystroke.
 */
export function searchTransactions(txns: CashTransaction[], query: string): CashTransaction[] {
  const q = query.trim().toLowerCase();
  if (!q) return txns;
  const terms = q.split(/\s+/);
  return txns.filter((t) => {
    const haystack = [
      t.description,
      t.merchant_name,
      t.category_name,
      Math.abs(t.amount).toFixed(2),
    ].filter(Boolean).join(" ").toLowerCase();
    return terms.every((term) => haystack.includes(term));
  });
}
