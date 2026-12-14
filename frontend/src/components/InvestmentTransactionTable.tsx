import { useState, useMemo, useEffect, useRef } from "react";
import { formatCurrency, formatDate, cn } from "@/lib/utils";
import { monthLabel } from "@/lib/monthLabel";
import { TableFilterBar, TableFrame } from "@/fog-ui/fog/table-filter-bar";
import type { Condition } from "@/fog-ui/fog/table-engine";
import type { SortOption } from "@/lib/transactionTable";
import { applyInvestmentFilters, investmentFields, txAmount } from "@/lib/investmentTransactions";
import { InvestmentTransactionDrawer } from "@/components/InvestmentTransactionDrawer";
import type { InvestmentTransaction } from "@/api/types";
import { useHashParam } from "@/hooks/useHashParam";
import { Pagination } from "@/components/ui/pagination";
import { usePagination } from "@/hooks/usePagination";
import { DataTable, type Column, type Grouping } from "@/fog-ui/fog/data-table";

// ── Sort / group configs ──────────────────────────────────────────────────────

const INV_SORT_FIELDS = [
  { key: "trade_date",                label: "Date"     },
  { key: "amount",                    label: "Amount"   },
  { key: "transaction_type",          label: "Type"     },
  { key: "account_name",              label: "Account"  },
  { key: "security_ticker",           label: "Security" },
];

const INV_GROUP_OPTIONS = [
  { value: "none",    label: "None"    },
  { value: "month",   label: "Month"   },
  { value: "type",    label: "Type"    },
  { value: "account", label: "Account" },
];

// ── Columns ───────────────────────────────────────────────────────────────────

const MUTED = "text-muted-foreground whitespace-nowrap";

function investmentColumns(showSecurity: boolean): Column<InvestmentTransaction>[] {
  return [
    { key: "date", header: "Date", className: "w-28", cellClassName: MUTED, cell: (tx) => formatDate(tx.trade_date) },
    ...(showSecurity ? [{
      key: "security",
      header: "Security",
      cellClassName: "max-w-0 w-full",
      cell: (tx: InvestmentTransaction) => (
        <>
          <p className="font-medium truncate">{tx.security_ticker ?? "—"}</p>
          {tx.security_name && <p className="text-xs text-muted-foreground truncate max-w-48">{tx.security_name}</p>}
        </>
      ),
    }] : []),
    { key: "account", header: "Account", cellClassName: cn(MUTED, "text-xs"), cell: (tx) => tx.account_name },
    { key: "type", header: "Type", cellClassName: cn(MUTED, "text-xs"), cell: (tx) => tx.transaction_type_category },
    { key: "qty", header: "Qty", numeric: true, className: "w-20", cellClassName: "text-muted-foreground text-xs", cell: (tx) => (tx.quantity > 0 ? tx.quantity.toLocaleString() : "—") },
    { key: "amount", header: "Amount", numeric: true, className: "w-28", cellClassName: "font-mono", cell: (tx) => formatCurrency(txAmount(tx)) },
  ];
}

// ── Props ─────────────────────────────────────────────────────────────────────

interface Props {
  transactions: InvestmentTransaction[];
  isLoading?: boolean;
  stickyOffset?: number;
  pageSize?: number;
  showSecurity?: boolean;
  onReprocessed?: () => void;
  invalidateKey?: unknown[];
}

// ── Component ─────────────────────────────────────────────────────────────────

export function InvestmentTransactionTable({ transactions, isLoading, stickyOffset = 0, pageSize = 250, showSecurity = true, onReprocessed }: Props) {
  const [filters, setFilters] = useState<Condition[]>([]);
  const [matchAll, setMatchAll] = useState(true);
  const [searchQuery, setSearchQuery] = useState("");
  const [groupBy, setGroupBy] = useState("month");
  const [primarySort, setPrimarySort] = useState<SortOption>({ field: "trade_date", dir: "desc" });
  const [secondarySort, setSecondarySort] = useState<SortOption | null>(null);
  const [page, setPage] = useState(0);

  const tableRef = useRef<HTMLDivElement>(null);

  const [selectedId, setSelectedId] = useHashParam("itxid", { replace: true });
  // Derived from the current rows, so a refetch (e.g. after a reprocess)
  // shows up in the open drawer instead of a stale snapshot.
  const selected = useMemo(
    () => (selectedId ? transactions.find((t) => t.id === selectedId) ?? null : null),
    [transactions, selectedId],
  );
  const setSelected = (tx: InvestmentTransaction | null) => setSelectedId(tx ? tx.id : null);

  // Keep the open row in view as the drawer steps through rows.
  useEffect(() => {
    if (!selected) return;
    const id = typeof CSS !== "undefined" && CSS.escape ? CSS.escape(selected.id) : selected.id;
    tableRef.current?.querySelector(`tr[data-row-key="${id}"]`)?.scrollIntoView({ block: "nearest", behavior: "instant" });
  }, [selected?.id]); // eslint-disable-line react-hooks/exhaustive-deps

  // Derive unique account names for field config
  const accounts = useMemo(() => {
    const names = new Set(transactions.map((t) => t.account_name));
    return Array.from(names).sort();
  }, [transactions]);

  const fields = useMemo(() => investmentFields(accounts), [accounts]);

  // Sort comparator — fields are INV_SORT_FIELDS keys
  function cmpBySort(s: SortOption, a: InvestmentTransaction, b: InvestmentTransaction): number {
    const mul = s.dir === "asc" ? 1 : -1;
    switch (s.field) {
      case "trade_date":       return mul * a.trade_date.localeCompare(b.trade_date);
      case "amount":           return mul * (txAmount(a) - txAmount(b));
      case "account_name":     return mul * (a.account_name ?? "").localeCompare(b.account_name ?? "");
      case "transaction_type": return mul * (a.transaction_type_category ?? "").localeCompare(b.transaction_type_category ?? "");
      case "security_ticker":  return mul * (a.security_ticker ?? "").localeCompare(b.security_ticker ?? "");
      default: return 0;
    }
  }

  function txGroupKey(tx: InvestmentTransaction): string {
    if (groupBy === "month")   return tx.trade_date.slice(0, 7);
    if (groupBy === "type")    return tx.transaction_type_category ?? "Unknown";
    if (groupBy === "account") return tx.account_name;
    return "";
  }

  function groupLabel(key: string): string {
    return groupBy === "month" ? monthLabel(key) : key;
  }

  const filtered = useMemo(() => {
    const postFilter = applyInvestmentFilters(transactions, fields, filters, matchAll);
    const q = searchQuery.trim().toLowerCase();
    if (!q) return postFilter;
    const terms = q.split(/\s+/);
    return postFilter.filter((t) => {
      const haystack = [t.security_ticker, t.security_name, t.account_name, t.transaction_type_category, txAmount(t).toFixed(2)]
        .filter(Boolean).join(" ").toLowerCase();
      return terms.every((term) => haystack.includes(term));
    });
  }, [transactions, fields, filters, matchAll, searchQuery]);

  const sorted = useMemo(() => {
    return [...filtered].sort((a, b) => {
      if (groupBy !== "none") {
        const gA = txGroupKey(a), gB = txGroupKey(b);
        if (gA !== gB) {
          const mul = (groupBy === "month" && primarySort.field === "trade_date")
            ? (primarySort.dir === "asc" ? 1 : -1)
            : 1;
          return gA < gB ? -mul : mul;
        }
      }
      const c1 = cmpBySort(primarySort, a, b);
      if (c1 !== 0) return c1;
      return secondarySort ? cmpBySort(secondarySort, a, b) : 0;
    });
  // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [filtered, primarySort, secondarySort, groupBy]);

  const { page: currentPage, pageItems: paginated } = usePagination(sorted, page, pageSize);

  const columns = useMemo(() => investmentColumns(showSecurity), [showSecurity]);
  const group = useMemo<Grouping<InvestmentTransaction> | undefined>(
    () => groupBy === "none" ? undefined : { of: txGroupKey, header: groupLabel, collapsible: true },
  // eslint-disable-next-line react-hooks/exhaustive-deps
  [groupBy]);

  const selectedIdx = selected ? paginated.findIndex((t) => t.id === selected.id) : -1;
  const prevTx = selectedIdx > 0 ? paginated[selectedIdx - 1] : null;
  const nextTx = selectedIdx < paginated.length - 1 ? paginated[selectedIdx + 1] : null;

  // The drawer brings its own keys (Escape, arrows) while it's open; the
  // table's rows take the arrows only while one of them has focus.
  return (
    <div className="flex overflow-hidden bg-card">
      <TableFrame
        top={stickyOffset}
        // The page's card is the border; the frame is only the sticky chrome.
        bare
        className="min-w-0 flex-1"
        toolbar={
          <TableFilterBar
            fields={fields}
            conditions={filters}
            onConditionsChange={(f) => { setFilters(f); setPage(0); }}
            matchAll={matchAll}
            onMatchAllChange={(v) => { setMatchAll(v); setPage(0); }}
            search={{ value: searchQuery, onChange: (q) => { setSearchQuery(q); setPage(0); } }}
            count={isLoading ? undefined : filtered.length}
            loading={isLoading}
            display={{
              groupBy: { value: groupBy, options: INV_GROUP_OPTIONS, onChange: (g) => { setGroupBy(g); setPage(0); } },
              sort: {
                fields: INV_SORT_FIELDS,
                primary: { key: primarySort.field, direction: primarySort.dir },
                onPrimary: (s) => { setPrimarySort({ field: s.key, dir: s.direction }); setPage(0); },
                secondary: secondarySort ? { key: secondarySort.field, direction: secondarySort.dir } : null,
                onSecondary: (s) => { setSecondarySort(s ? { field: s.key, dir: s.direction } : null); setPage(0); },
              },
            }}
          />
        }
        footer={isLoading ? undefined : (
          <Pagination variant="range" page={currentPage} pageSize={pageSize} total={sorted.length} onPageChange={setPage} className="border-t-0" />
        )}
      >
        <div ref={tableRef}>
          <DataTable
            caption="Investment transactions"
            columns={columns}
            rows={paginated}
            rowKey={(tx) => tx.id}
            group={group}
            onRowClick={(tx) => setSelected(tx.id === selected?.id ? null : tx)}
            onRowFocus={(tx) => { if (selected) setSelected(tx); }}
            activeRowKey={selected?.id ?? null}
            loading={isLoading}
            skeletonRows={8}
            empty="No investment transactions"
            noMatch="No investment transactions match the current filters."
            filtered={filters.length > 0 || searchQuery.trim() !== ""}
            stickyHeader
          />
        </div>
      </TableFrame>

      <div
        className={cn(
          "shrink-0 transition-[width] duration-200 overflow-hidden",
          selected ? "w-80" : "w-0"
        )}
      >
        {selected && (
          <InvestmentTransactionDrawer
            inline
            tx={selected}
            onClose={() => setSelected(null)}
            onReprocessed={onReprocessed}
            onPrev={prevTx ? () => setSelected(prevTx) : undefined}
            onNext={nextTx ? () => setSelected(nextTx) : undefined}
            onFirst={paginated[0] ? () => setSelected(paginated[0]) : undefined}
            onLast={paginated.at(-1) ? () => setSelected(paginated.at(-1)!) : undefined}
          />
        )}
      </div>
    </div>
  );
}
