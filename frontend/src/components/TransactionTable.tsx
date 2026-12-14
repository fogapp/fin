import { useState, useMemo, useEffect, useRef, useDeferredValue } from "react";
import { useLocation } from "react-router-dom";
import { useQuery, useMutation, useQueryClient, useIsFetching } from "@tanstack/react-query";
import { ArrowLeftRight, Clock, CreditCard, Download, RefreshCw, Square, SquareCheck } from "lucide-react";
import { formatCurrency, formatDate, cn } from "@/lib/utils";
import { toast } from "@/components/ui/toast";
import { amountColor, paymentSettlementStatus } from "@/lib/transactions";
import { monthLabel } from "@/lib/monthLabel";
import { useHashParam } from "@/hooks/useHashParam";
import { queries } from "@/api/queries";
import { api } from "@/api/client";
import { TableFilterBar, TableFrame, TableIconButton } from "@/fog-ui/fog/table-filter-bar";
import type { Condition } from "@/fog-ui/fog/table-engine";
import { useTransactionDefaults } from "@/hooks/useTransactionDefaults";
import { buildTransactionsCsv, downloadCsv } from "@/lib/csv";
import { ExportToOfficeButton } from "@/components/ExportToOfficeButton";
import { TransactionDrawer } from "@/components/TransactionDrawer";
import { BulkActionBar } from "@/components/BulkActionBar";
import {
  ALL_COLUMNS, COLUMN_LABELS, GROUP_OPTIONS, SORT_FIELDS, rowGroupKey, toCondition, toWire,
  type ColumnKey, type GroupByKey, type SortOption,
} from "@/lib/transactionTable";
import { useCashFields } from "@/components/transactionFilterFields";
import { useTransactionRows } from "@/hooks/useTransactionRows";
import type { CashTransaction } from "@/api/types";
import { invalidate, keys } from "@/api/keys";
import { Pagination } from "@/components/ui/pagination";
import { SavedItemsMenu } from "@/components/SavedItemsMenu";
import { DataTable, type Column, type Grouping, type SortState } from "@/fog-ui/fog/data-table";
import { useRowSelection } from "@/fog-ui/fog/table-state";

export type TransactionColumn = "date" | "description" | "merchant" | "category" | "account" | "amount" | "tags" | "note";

interface Props {
  transactions: CashTransaction[];
  isLoading?: boolean;
  columns?: TransactionColumn[];
  resetKey?: unknown;
  stickyOffset?: number;
  initialFilters?: Condition[];
  /** Server-side scope for the Office export — the filter this table's page
   *  already applied before handing over `transactions` (an account, a
   *  category, a tag). The table's own filters, search and transfer toggle
   *  are added to it; without it an export would reach past the page. */
  exportScope?: Record<string, string | number | undefined>;
}

function rowGroupLabel(key: string, groupBy: GroupByKey): string {
  return groupBy === "month" ? monthLabel(key) : key;
}

const NONE = <span className="opacity-30">—</span>;

interface ColumnOptions {
  columns: ColumnKey[];
  combineMerchantDesc: boolean;
  codeStyleFallback: boolean;
  showTransfers: boolean;
}

/**
 * The table's columns for the chosen keys. "tags" and "note" aren't columns of
 * their own: they print under the description, so they never add a cell.
 * Date and amount sort through the Display popover's first sort (useTransactionRows
 * orders the rows), so the table only marks them `sortable`.
 */
function transactionColumns({ columns, combineMerchantDesc, codeStyleFallback, showTransfers }: ColumnOptions): Column<CashTransaction>[] {
  const out: Column<CashTransaction>[] = [];
  const has = (c: ColumnKey) => columns.includes(c);
  const muted = "text-muted-foreground whitespace-nowrap";
  if (has("date")) {
    out.push({ key: "date", header: "Date", sortable: true, firstDirection: "desc", className: "w-28", cellClassName: muted, cell: (tx) => formatDate(tx.transaction_date) });
  }
  if (has("description") || (combineMerchantDesc && has("merchant"))) {
    out.push({
      key: "description",
      header: combineMerchantDesc ? "Merchant" : "Description",
      cellClassName: "max-w-0 w-full",
      cell: (tx) => (
        <DescriptionCell tx={tx} combineMerchantDesc={combineMerchantDesc} codeStyleFallback={codeStyleFallback}
          showTransfers={showTransfers} showTags={has("tags")} showNote={has("note")} />
      ),
    });
  }
  if (!combineMerchantDesc && has("merchant")) {
    out.push({ key: "merchant", header: "Merchant", cellClassName: muted, cell: (tx) => tx.merchant_name ?? NONE });
  }
  if (has("category")) out.push({ key: "category", header: "Category", cellClassName: muted, cell: (tx) => tx.category_name ?? NONE });
  if (has("account")) out.push({ key: "account", header: "Account", cellClassName: muted, cell: (tx) => tx.account_name ?? NONE });
  if (has("type")) out.push({ key: "type", header: "Type", cellClassName: cn(muted, "capitalize"), cell: (tx) => tx.transaction_type ?? NONE });
  if (has("amount")) {
    out.push({
      key: "amount", header: "Amount", sortable: true, firstDirection: "desc", numeric: true, className: "w-28",
      cellClassName: (tx) => cn("font-mono", amountColor(tx)),
      cell: (tx) => formatCurrency(tx.amount),
    });
  }
  return out;
}

export function TransactionTable({ transactions, isLoading, columns: columnsProp, resetKey, stickyOffset = 0, initialFilters, exportScope }: Props) {
  const defaults = useTransactionDefaults();
  const qc = useQueryClient();
  const [primarySort, setPrimarySort] = useState<SortOption>(defaults.primarySort);
  const [secondarySort, setSecondarySort] = useState<SortOption | null>(defaults.secondarySort);
  const [columns, setColumns] = useState<ColumnKey[]>((columnsProp as ColumnKey[] | undefined) ?? defaults.columns);
  const [groupBy, setGroupBy] = useState<GroupByKey>(defaults.groupBy);
  const pageSize = defaults.pageSize;
  const combineMerchantDesc = defaults.combineMerchantDesc;
  const codeStyleFallback = defaults.codeStyleFallback;
  const showTransfers = defaults.showTransfers;
  const showCheckboxes = defaults.showCheckboxes;
  const [page, setPage] = useState(0);
  // TableFrame sticks the strip and the bulk bar above the table, and the
  // header under both; the side panel's header lines up with them (the frame
  // reports their height).
  const [stripHeight, setStripHeight] = useState(37);
  const tableRef = useRef<HTMLDivElement>(null);
  const location = useLocation();
  const filterKey = `txn_filters:${location.pathname}`;
  // Explicit initial filters (e.g. chart drill-down URL params) win; otherwise
  // restore the filters persisted for this path from sessionStorage.
  const [filters, setFilters] = useState<Condition[]>(() => {
    if (initialFilters?.length) return initialFilters;
    try { return (JSON.parse(sessionStorage.getItem(filterKey) ?? "[]") as Condition[]).map(toCondition); } catch { return []; }
  });
  const [matchAll, setMatchAll] = useState(true);
  const fields = useCashFields(filters);
  const [activeViewId, setActiveViewId] = useState<string | null>(null);
  const [searchQuery, setSearchQuery] = useState("");

  // Persist filters to sessionStorage whenever they change
  useEffect(() => {
    sessionStorage.setItem(filterKey, JSON.stringify(filters));
  }, [filters, filterKey]);

  const { data: savedViews = [] } = useQuery(queries.savedViews());

  const createView = useMutation({
    mutationFn: (name: string) =>
      api.post<import("@/api/types").SavedView>("/saved_views", {
        name,
        conditions: filters.map(toWire),
        match_all: matchAll,
        group_by: groupBy,
        primary_sort: primarySort,
        secondary_sort: secondarySort,
      }),
    onSuccess: (view) => {
      invalidate(qc, keys.savedViews);
      setActiveViewId(view.id);
    },
  });

  const deleteView = useMutation({
    mutationFn: (id: string) => api.delete(`/saved_views/${id}`),
    onSuccess: (_: unknown, id: string) => {
      invalidate(qc, keys.savedViews);
      if (activeViewId === id) setActiveViewId(null);
    },
  });

  function applyView(view: import("@/api/types").SavedView) {
    setActiveViewId(view.id);
    setMatchAll(view.match_all);
    setFilters(view.conditions.map(toCondition));
    if (view.group_by != null) setGroupBy(view.group_by as GroupByKey);
    if (view.primary_sort != null) setPrimarySort(view.primary_sort as SortOption);
    if (view.secondary_sort !== undefined) setSecondarySort((view.secondary_sort ?? null) as SortOption | null);
    setPage(0);
  }
  const [rawTxId, setTxId] = useHashParam("txid", { replace: true });

  const selected = useMemo(
    () => (rawTxId ? transactions.find((t) => t.id === rawTxId) ?? null : null),
    [transactions, rawTxId],
  );

  // Keep the open row in view as the panel steps through rows.
  useEffect(() => {
    if (!selected) return;
    const id = typeof CSS !== "undefined" && CSS.escape ? CSS.escape(selected.id) : selected.id;
    tableRef.current?.querySelector(`tr[data-row-key="${id}"]`)?.scrollIntoView({ block: "nearest", behavior: "instant" });
  }, [selected?.id]); // eslint-disable-line react-hooks/exhaustive-deps

  // Search is deferred so keystrokes stay responsive: the input re-renders
  // immediately while the filtered rows catch up in a non-blocking pass.
  const deferredSearchQuery = useDeferredValue(searchQuery);

  const { searched, paginated, page: currentPage } = useTransactionRows(transactions, {
    filters, matchAll, showTransfers, primarySort, secondarySort, groupBy,
    searchQuery: deferredSearchQuery, page, pageSize,
  });

  // The selection only ever holds rows on this page: a row that a filter,
  // search or page turn takes away leaves it, so the bulk bar can't act on
  // rows nobody can see.
  const pageIds = useMemo(() => paginated.map((tx) => tx.id), [paginated]);
  const selection = useRowSelection(pageIds);

  const prevResetKey = useRef(resetKey);
  useEffect(() => {
    if (prevResetKey.current === resetKey) return;
    prevResetKey.current = resetKey;
    setPage(0);
    setTxId(null);
    setFilters(initialFilters ?? []);
    selection.clear();
  }, [resetKey]); // eslint-disable-line react-hooks/exhaustive-deps

  const tableColumns = useMemo(
    () => transactionColumns({ columns, combineMerchantDesc, codeStyleFallback, showTransfers }),
    [columns, combineMerchantDesc, codeStyleFallback, showTransfers],
  );

  const group = useMemo<Grouping<CashTransaction> | undefined>(
    () => groupBy === "none" ? undefined : {
      of: (tx) => rowGroupKey(tx, groupBy),
      header: (key) => rowGroupLabel(key, groupBy),
      collapsible: true,
    },
    [groupBy],
  );

  const sort: SortState = { key: primarySort.field, direction: primarySort.dir };

  const idx = selected ? paginated.findIndex((t) => t.id === selected.id) : -1;
  const prevTx = idx > 0 ? paginated[idx - 1] : null;
  const nextTx = idx < paginated.length - 1 ? paginated[idx + 1] : null;
  const filtered = filters.length > 0 || searchQuery.trim() !== "";

  return (
    <div className="flex min-h-screen">
      <TableFrame
        top={stickyOffset}
        // The page's card is the border; the frame is only the sticky chrome.
        bare
        onChromeResize={setStripHeight}
        className="min-w-0 flex-1"
        toolbar={
          <TableFilterBar
            fields={fields}
            conditions={filters}
            onConditionsChange={(f) => { setFilters(f); setPage(0); setActiveViewId(null); }}
            matchAll={matchAll}
            onMatchAllChange={(v) => { setMatchAll(v); setActiveViewId(null); }}
            search={{ value: searchQuery, onChange: (q) => { setSearchQuery(q); setPage(0); } }}
            count={isLoading ? undefined : searched.length}
            loading={isLoading}
            display={{
              groupBy: { value: groupBy, options: GROUP_OPTIONS, onChange: setGroupBy },
              sort: {
                fields: SORT_FIELDS,
                primary: { key: primarySort.field, direction: primarySort.dir },
                onPrimary: (s) => { setPrimarySort({ field: s.key, dir: s.direction }); setPage(0); },
                secondary: secondarySort ? { key: secondarySort.field, direction: secondarySort.dir } : null,
                onSecondary: (s) => { setSecondarySort(s ? { field: s.key, dir: s.direction } : null); setPage(0); },
              },
              columns: {
                all: DISPLAY_COLUMNS,
                hidden: ALL_COLUMNS.filter((c) => !columns.includes(c)),
                // Choices made here become the default for the next visit,
                // unless the page chose this table's columns itself.
                onHiddenChange: (hidden) => {
                  const next = ALL_COLUMNS.filter((c) => !hidden.includes(c));
                  setColumns(next);
                  if (!columnsProp) defaults.setColumns(next);
                },
              },
              extras: <ShowTransfersSwitch on={showTransfers} onChange={defaults.setShowTransfers} />,
            }}
            actions={
              <>
                {/* Hiding the checkbox column drops any in-progress selection so the
                    bulk bar can't act on rows the user can no longer see. */}
                <TableIconButton
                  label={showCheckboxes ? "Hide selection checkboxes" : "Show selection checkboxes"}
                  aria-pressed={showCheckboxes}
                  className={cn(showCheckboxes && "text-foreground")}
                  onClick={() => { defaults.setShowCheckboxes(!showCheckboxes); selection.clear(); }}
                >
                  {showCheckboxes ? <SquareCheck /> : <Square />}
                </TableIconButton>

                <RefreshButton />

                {/* Export what the table currently shows (all pages, current sort) —
                    selected rows only when a selection is active. */}
                <TableIconButton
                  label="Export CSV"
                  disabled={searched.length === 0}
                  onClick={() => {
                    const ticked = new Set(selection.selected);
                    const rows = ticked.size > 0 ? searched.filter((t) => ticked.has(t.id)) : searched;
                    downloadCsv(`transactions-${new Date().toISOString().slice(0, 10)}.csv`, buildTransactionsCsv(rows));
                  }}
                >
                  <Download />
                </TableIconButton>

                {/* The same table, as a spreadsheet in Office. The server rebuilds it
                    from these filters rather than taking the loaded rows, so the sheet
                    covers the whole filtered set and can be refreshed later. */}
                <ExportToOfficeButton
                  dataset="transactions"
                  filters={{
                    ...exportScope,
                    conditions: filters.length > 0 ? filters.map(toWire) : undefined,
                    match_all: filters.length > 0 ? matchAll : undefined,
                    search: searchQuery.trim() || undefined,
                    show_transfers: showTransfers ? undefined : false,
                  }}
                />

                <SavedItemsMenu
                  noun="view"
                  saveLabel="Save current as view"
                  items={savedViews}
                  activeId={activeViewId}
                  saving={createView.isPending}
                  onSave={(name) => createView.mutateAsync(name)}
                  onApply={applyView}
                  onDelete={(view) => deleteView.mutate(view.id)}
                  className="shrink-0"
                />
              </>
            }
          />
        }
        bulk={<BulkActionBar ids={selection.selected} onClear={selection.clear} />}
        footer={isLoading ? undefined : (
          <Pagination variant="range" page={currentPage} pageSize={pageSize} total={searched.length} onPageChange={setPage} className="border-t-0" />
        )}
      >
        <div ref={tableRef}>
          <DataTable
            caption="Transactions"
            columns={tableColumns}
            rows={paginated}
            rowKey={(tx) => tx.id}
            sort={sort}
            onSortChange={(s) => { if (s) setPrimarySort({ field: s.key, dir: s.direction }); setPage(0); }}
            group={group}
            selection={showCheckboxes ? {
              ...selection,
              rowLabel: (tx) => `Select transaction ${tx.description}`,
              allLabel: "Select all rows on this page",
            } : undefined}
            onRowClick={(tx) => setTxId(tx.id === selected?.id ? null : tx.id)}
            // With the panel open, the arrow keys walk it along with the rows.
            onRowFocus={(tx) => { if (selected) setTxId(tx.id); }}
            activeRowKey={selected?.id ?? null}
            loading={isLoading}
            skeletonRows={8}
            empty="No transactions yet."
            noMatch="No transactions match the current filters."
            filtered={filtered}
            stickyHeader
          />
        </div>
      </TableFrame>

      {/* Sliding detail panel */}
      <div
        className={cn(
          "flex-shrink-0 border-l overflow-y-auto transition-[width] duration-200 sticky self-start",
          selected ? "w-80" : "w-0"
        )}
        style={{ top: stickyOffset, height: `calc(100vh - ${stickyOffset}px)` }}
      >
        {selected && (
          <TransactionDrawer
            tx={selected}
            headerHeight={stripHeight}
            onClose={() => setTxId(null)}
            onPrev={prevTx ? () => setTxId(String(prevTx.id)) : undefined}
            onNext={nextTx ? () => setTxId(String(nextTx.id)) : undefined}
            onFirst={paginated[0] ? () => setTxId(String(paginated[0].id)) : undefined}
            onLast={paginated.at(-1) ? () => setTxId(String(paginated.at(-1)!.id)) : undefined}
          />
        )}
      </div>
    </div>
  );
}

// ── Helpers ───────────────────────────────────────────────────────────────────

const DISPLAY_COLUMNS = ALL_COLUMNS.map((key) => ({ key, label: COLUMN_LABELS[key] }));

/** "Show transfers", in the Display popover under fog-ui's own sections. */
function ShowTransfersSwitch({ on, onChange }: { on: boolean; onChange: (v: boolean) => void }) {
  return (
    <button
      type="button"
      onClick={() => onChange(!on)}
      role="switch"
      aria-checked={on}
      className="flex items-center gap-2 rounded text-left focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-primary"
    >
      <div className={cn("relative h-4 w-7 shrink-0 rounded-full transition-colors", on ? "bg-primary" : "bg-input")}>
        {/* Knob is deliberately bg-white (not a semantic token): it must stay
            light on top of both the bg-primary and bg-input track colors. */}
        <div className={cn("absolute top-0.5 h-3 w-3 rounded-full bg-white shadow transition-transform", on ? "translate-x-3.5" : "translate-x-0.5")} />
      </div>
      <span className="text-xs text-muted-foreground">Show transfers</span>
    </button>
  );
}

/** Refresh control in its own component so useIsFetching subscription churn
 *  (every background page arrival) re-renders this button, not the table. */
function RefreshButton() {
  const qc = useQueryClient();
  const isFetchingTxns = useIsFetching({ queryKey: keys.cashTransactions }) > 0;
  const refreshPending = useRef(false);

  function refresh() {
    refreshPending.current = true;
    invalidate(qc, keys.cashTransactions);
  }

  useEffect(() => {
    if (!isFetchingTxns && refreshPending.current) {
      refreshPending.current = false;
      toast.success("Table refreshed");
    }
  }, [isFetchingTxns]);

  return (
    <TableIconButton label="Refresh" onClick={refresh} disabled={isFetchingTxns}>
      <RefreshCw className={isFetchingTxns ? "animate-spin" : ""} />
    </TableIconButton>
  );
}

/** The description, with the chips under it: a transfer, a payment awaiting
 *  settlement, tags and the note. */
function DescriptionCell({ tx, combineMerchantDesc, codeStyleFallback, showTransfers, showTags, showNote }: {
  tx: CashTransaction;
  combineMerchantDesc: boolean;
  codeStyleFallback: boolean;
  showTransfers: boolean;
  showTags: boolean;
  showNote: boolean;
}) {
  const settlementStatus = paymentSettlementStatus(tx);
  return (
    <>
      {tx.loan_name
        ? <p className="truncate">{tx.loan_name}</p>
        : combineMerchantDesc && !tx.merchant_name && codeStyleFallback
          ? <code className="inline-block max-w-full truncate rounded bg-muted px-1.5 py-0.5 font-mono text-xs text-muted-foreground">{tx.description}</code>
          : <p className="truncate">{combineMerchantDesc ? (tx.merchant_name ?? tx.description) : tx.description}</p>
      }
      {((showTags && tx.tags.length > 0) || (showNote && tx.memo) || (tx.transfer_id && (showTransfers || (tx.transfer_include_in_spend && tx.amount < 0))) || settlementStatus) && (
        <div className="mt-0.5 flex items-center gap-1.5 overflow-hidden">
          {tx.transfer_id && (showTransfers || (tx.transfer_include_in_spend && tx.amount < 0)) && (
            <span className="inline-flex shrink-0 items-center gap-1 rounded-full bg-muted px-1.5 py-px text-tiny font-medium text-muted-foreground">
              {tx.transfer_kind === "credit_card_payment" ? <CreditCard size={9} /> : <ArrowLeftRight size={9} />}
              {tx.transfer_kind === "credit_card_payment"
                ? "Card payment"
                : tx.transfer_kind === "loan_payment"
                  ? "Loan payment"
                  : "Transfer"}
            </span>
          )}
          {settlementStatus && (
            <span className="inline-flex shrink-0 items-center gap-1 rounded-full bg-muted px-1.5 py-px text-tiny font-medium text-muted-foreground">
              <Clock size={9} />
              {settlementStatus === "awaiting" ? "Pending settlement" : "Unmatched payment"}
            </span>
          )}
          {showTags && tx.tags.map((tag) => (
            <span key={tag.id} className="shrink-0 rounded-full bg-primary/10 px-1.5 py-px text-tiny font-medium text-primary">
              {tag.name}
            </span>
          ))}
          {showNote && tx.memo && (
            <span className="truncate text-xs text-muted-foreground">{tx.memo}</span>
          )}
        </div>
      )}
    </>
  );
}
