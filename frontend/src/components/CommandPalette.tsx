import { useMemo, useState } from "react";
import { useNavigate } from "react-router-dom";
import { keepPreviousData, useQuery } from "@tanstack/react-query";
import type { LucideIcon } from "lucide-react";
import { Store, Tags, Tag as TagIcon, Landmark, ArrowLeftRight, CreditCard, TrendingUp } from "lucide-react";
import { queries } from "@/api/queries";
import { useDebounced } from "@/hooks/useDebounced";
import { formatCurrency } from "@/lib/utils";
import { Palette, PaletteGroup, PaletteItem } from "@/fog-ui/fog/palette";
import type {
  SearchResults, SearchMerchantResult, SearchCategoryResult, SearchTagResult,
  SearchAccountResult, SearchTransactionResult, SearchLoanResult,
  SearchInvestmentTransactionResult, SearchSecurityResult,
} from "@/api/types";

// ── Cmd+K search ────────────────────────────────────────────────────────────
// fog-ui's palette over GET /search: the server finds and orders the rows, so
// the palette shows them as given (filter={false}), one group per result
// type in GROUP_META's order. The palette's field, arrows, Enter and Escape
// are fog-ui's (cmdk); fin keeps the search, the rows and where each goes.

type FlatItem =
  | { type: "merchant"; key: string; row: SearchMerchantResult }
  | { type: "category"; key: string; row: SearchCategoryResult }
  | { type: "tag"; key: string; row: SearchTagResult }
  | { type: "account"; key: string; row: SearchAccountResult }
  | { type: "transaction"; key: string; row: SearchTransactionResult }
  | { type: "loan"; key: string; row: SearchLoanResult }
  | { type: "investment_transaction"; key: string; row: SearchInvestmentTransactionResult }
  | { type: "security"; key: string; row: SearchSecurityResult };

const GROUP_META: { type: FlatItem["type"]; label: string; icon: LucideIcon }[] = [
  { type: "merchant", label: "Merchants", icon: Store },
  { type: "category", label: "Categories", icon: Tags },
  { type: "tag", label: "Tags", icon: TagIcon },
  { type: "account", label: "Accounts", icon: Landmark },
  { type: "transaction", label: "Transactions", icon: ArrowLeftRight },
  { type: "loan", label: "Loans", icon: CreditCard },
  { type: "investment_transaction", label: "Investment Transactions", icon: TrendingUp },
  { type: "security", label: "Securities", icon: TrendingUp },
];

function buildFlat(data: SearchResults | undefined): FlatItem[] {
  if (!data) return [];
  const items: FlatItem[] = [
    ...data.merchants.map((row) => ({ type: "merchant" as const, key: `merchant-${row.id}`, row })),
    ...data.categories.map((row) => ({ type: "category" as const, key: `category-${row.id}`, row })),
    ...data.tags.map((row) => ({ type: "tag" as const, key: `tag-${row.id}`, row })),
    ...data.accounts.map((row) => ({ type: "account" as const, key: `account-${row.id}`, row })),
    ...data.transactions.map((row) => ({ type: "transaction" as const, key: `transaction-${row.id}`, row })),
    ...data.loans.map((row) => ({ type: "loan" as const, key: `loan-${row.id}`, row })),
    // Only a transaction whose security page we can actually link to.
    ...data.investment_transactions
      .filter((row) => row.security_id)
      .map((row) => ({ type: "investment_transaction" as const, key: `it-${row.id}`, row })),
    ...data.securities.map((row) => ({ type: "security" as const, key: `security-${row.id}`, row })),
  ];
  return items;
}

function hrefFor(item: FlatItem): string {
  switch (item.type) {
    case "merchant":    return `/merchants#id=${item.row.id}`;
    case "category":    return `/categories#id=${item.row.id}`;
    case "tag":         return `/tags#id=${item.row.id}`;
    case "account":     return `/accounts#id=${item.row.id}`;
    case "transaction": return `/transactions/${item.row.id}`;
    case "loan":        return `/loans/${item.row.id}`;
    case "investment_transaction":
      return `/holdings/${encodeURIComponent(item.row.security_ticker ?? item.row.security_id ?? "")}`;
    case "security":    return `/market/${item.row.ticker ?? item.row.id}`;
  }
}

function describe(item: FlatItem): { primary: string; secondary?: string; meta?: string } {
  switch (item.type) {
    case "merchant":
      return { primary: item.row.name, secondary: item.row.category_name ?? undefined };
    case "category":
      return { primary: item.row.name, secondary: item.row.parent_name ?? undefined };
    case "tag":
      return { primary: item.row.name };
    case "account":
      return { primary: item.row.name, secondary: item.row.account_type ?? undefined };
    case "transaction":
      return {
        primary: item.row.description ?? "—",
        secondary: item.row.merchant_name ?? item.row.category_name ?? undefined,
        meta: formatCurrency(item.row.amount),
      };
    case "loan":
      return { primary: item.row.name, secondary: item.row.lender ?? undefined };
    case "investment_transaction":
      return {
        primary: item.row.description ?? "—",
        secondary: item.row.security_ticker ?? undefined,
        meta: item.row.amount != null ? formatCurrency(item.row.amount) : undefined,
      };
    case "security":
      return { primary: item.row.ticker ?? item.row.name ?? "—", secondary: item.row.ticker ? (item.row.name ?? undefined) : undefined };
  }
}

export function CommandPalette({ open, onOpenChange }: {
  open: boolean;
  onOpenChange: (open: boolean) => void;
}) {
  const navigate = useNavigate();
  const [query, setQuery] = useState("");
  const debouncedQuery = useDebounced(query, 150);
  const trimmed = debouncedQuery.trim();

  const { data, isFetching } = useQuery({
    ...queries.search(trimmed),
    enabled: trimmed.length > 0,
    placeholderData: keepPreviousData,
  });

  const flat = useMemo(() => (trimmed.length > 0 ? buildFlat(data) : []), [data, trimmed]);

  // Reset per-open-cycle state without an effect: clear the query when the
  // dialog transitions closed (adjust-state-during-render, same pattern as
  // TransactionDrawer's per-transaction reset).
  const [prevOpen, setPrevOpen] = useState(open);
  if (prevOpen !== open) {
    setPrevOpen(open);
    if (!open) setQuery("");
  }

  function select(item: FlatItem) {
    navigate(hrefFor(item));
    onOpenChange(false);
  }

  return (
    <Palette
      open={open}
      onOpenChange={onOpenChange}
      title="Search"
      placeholder="Search merchants, categories, transactions, accounts…"
      search={query}
      onSearchChange={setQuery}
      filter={false}
      loading={trimmed.length > 0 && isFetching && flat.length === 0}
      loadingText="Searching…"
      empty={
        trimmed.length === 0
          ? "Search merchants, categories, tags, accounts, transactions, loans, and investments."
          : <>No results for &ldquo;{trimmed}&rdquo;</>
      }
      footer={<span>↑↓ to move · ↵ to open · esc to close</span>}
    >
      {GROUP_META.map((g) => {
        const items = flat.filter((f) => f.type === g.type);
        if (items.length === 0) return null;
        const Icon = g.icon;
        return (
          <PaletteGroup key={g.type} heading={g.label}>
            {items.map((item) => {
              const { primary, secondary, meta } = describe(item);
              return (
                <PaletteItem
                  key={item.key}
                  value={item.key}
                  icon={<Icon size={14} className="shrink-0 text-muted-foreground" />}
                  hint={meta && <span className="font-mono text-sm tabular-nums">{meta}</span>}
                  onSelect={() => select(item)}
                >
                  {primary}
                  {secondary && <span className="text-muted-foreground"> · {secondary}</span>}
                </PaletteItem>
              );
            })}
          </PaletteGroup>
        );
      })}
    </Palette>
  );
}
