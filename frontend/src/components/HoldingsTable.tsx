import { useState, useMemo } from "react";
import { useNavigate } from "react-router-dom";
import { RefreshCw, ChevronRight } from "lucide-react";
import { Button } from "@/components/ui/button";
import { formatCurrency, cn, moneyColor } from "@/lib/utils";
import { ALL_HOLDING_COLUMNS, COLUMN_LABELS, holdingDisplayName, holdingFields, holdingSubtitle } from "./holdings/types";
import type { GroupBy, HoldingColumn, HoldingRow, SortDir, SortField } from "./holdings/types";
import { HoldingDrawer } from "./holdings/HoldingDrawer";
import { useHashParam } from "@/hooks/useHashParam";
import { ExportToOfficeButton } from "@/components/ExportToOfficeButton";
import type { OfficeDataset } from "@/api/types";
import { TableFilterBar, TableFrame, TableIconButton } from "@/fog-ui/fog/table-filter-bar";
import { applyConditions, type Condition } from "@/fog-ui/fog/table-engine";
import { DataTable, type Column, type Grouping } from "@/fog-ui/fog/data-table";

export type { HoldingRow, HoldingColumn } from "./holdings/types";

interface Props {
  holdings: HoldingRow[];
  isLoading?: boolean;
  columns?: HoldingColumn[];
  onRefresh?: () => void;
  isRefreshing?: boolean;
  /** Which Office dataset this table's rows come from — `portfolio` for the
   *  consolidated view, `holdings` for an account's own positions. Omitted
   *  where no dataset matches (the crypto section's synthesized rows), which
   *  simply leaves the export off that table. */
  exportDataset?: OfficeDataset;
  /** Extra server-side scope for the export, e.g. the account being viewed. */
  exportScope?: Record<string, string | number | undefined>;
}

// ── Constants ─────────────────────────────────────────────────────────────────

const DEFAULT_COLUMNS: HoldingColumn[] = [
  "ticker", "quantity", "price", "market_value", "cost_basis", "unrealized_gl", "unrealized_gl_pct",
];

// Figure columns: right-aligned, tabular numerals.
const NUMERIC: Set<HoldingColumn> = new Set([
  "quantity", "price", "market_value", "cost_basis",
  "unrealized_gl", "unrealized_gl_pct", "est_annual_income", "dividend_yield",
]);

const DISPLAY_COLUMNS = ALL_HOLDING_COLUMNS.map((key) => ({ key, label: COLUMN_LABELS[key] }));
const GROUP_OPTIONS = [{ value: "none", label: "None" }, { value: "asset_class", label: "Asset Class" }];

// Rows mounted before the "Show all" expander — large portfolios were
// rendering thousands of <tr> at once on first paint.
const ROW_CAP = 100;

/** G/L tint. Unlike plain `moneyColor`, a zero G/L reads as a (green) gain —
 * the table prints it as "+$0.00", so the color must match the sign. */
function glColor(val: number) {
  return moneyColor(val) || "text-positive";
}

// ── Sorting ───────────────────────────────────────────────────────────────────

function getValue(h: HoldingRow, field: SortField): number | string {
  switch (field) {
    // Sort by what the column actually prints, so a labelled holding files
    // under its label rather than under a ticker nobody can see.
    case "ticker":            return (holdingDisplayName(h) ?? "").toLowerCase();
    case "quantity":          return h.quantity;
    case "price":             return h.price;
    case "market_value":      return h.market_value;
    case "cost_basis":        return h.cost_basis ?? 0;
    case "unrealized_gl":     return h.unrealized_gl;
    case "unrealized_gl_pct": return h.unrealized_gl_pct;
    case "est_annual_income": return h.est_annual_income ?? 0;
    case "dividend_yield":    return h.dividend_yield ?? 0;
    case "asset_class":       return (h.asset_class ?? "").toLowerCase();
    default:                  return 0;
  }
}

function sortHoldings(items: HoldingRow[], field: SortField, dir: SortDir): HoldingRow[] {
  return [...items].sort((a, b) => {
    const va = getValue(a, field);
    const vb = getValue(b, field);
    const cmp = typeof va === "string" ? va.localeCompare(vb as string) : (va as number) - (vb as number);
    return dir === "asc" ? cmp : -cmp;
  });
}

// ── Main component ────────────────────────────────────────────────────────────

export function HoldingsTable({ holdings, isLoading, columns: columnsProp, onRefresh, isRefreshing, exportDataset, exportScope }: Props) {
  const navigate = useNavigate();

  const [search, setSearch]             = useState("");
  const [sortField, setSortField]       = useState<SortField>("market_value");
  const [sortDir, setSortDir]           = useState<SortDir>("desc");
  const [groupBy, setGroupBy]           = useState<GroupBy>("none");
  const [visibleCols, setVisibleCols]   = useState<HoldingColumn[]>(columnsProp ?? DEFAULT_COLUMNS);
  const [filters, setFilters]           = useState<Condition[]>([]);
  const [matchAll, setMatchAll]         = useState(true);
  // The side panel's header lines up with the strip (TableFrame reports its height).
  const [stripHeight, setStripHeight] = useState(37);
  // Selected row lives in the URL hash, like the transaction drawer.
  const [selectedId, setSelectedId] = useHashParam("hid", { replace: true });


  // ── Filter & sort ───────────────────────────────────────────────────────────

  const q = search.trim().toLowerCase();
  const fields = useMemo(() => holdingFields(holdings), [holdings]);

  const displayed = useMemo(() => {
    let rows = holdings;

    const terms = q ? q.split(/\s+/) : [];
    if (terms.length) {
      rows = rows.filter((h) => {
        const haystack = `${h.label ?? ""} ${h.ticker ?? ""} ${h.name ?? ""}`.toLowerCase();
        return terms.every((t) => haystack.includes(t));
      });
    }

    if (filters.length) rows = applyConditions(rows, fields, filters, matchAll);

    return sortHoldings(rows, sortField, sortDir);
  }, [holdings, q, fields, filters, matchAll, sortField, sortDir]);

  // Grouped rows come group by group (asset classes A–Z), so the cap below
  // takes the first groups whole, as the table draws them.
  const groupOf = (h: HoldingRow) => h.asset_class ?? "Unknown";
  const ordered = useMemo(() => {
    if (groupBy === "none") return displayed;
    const map = new Map<string, HoldingRow[]>();
    for (const h of displayed) {
      const key = groupOf(h);
      if (!map.has(key)) map.set(key, []);
      map.get(key)!.push(h);
    }
    return [...map.entries()].sort(([a], [b]) => a.localeCompare(b)).flatMap(([, rows]) => rows);
  }, [displayed, groupBy]);
  // Each group's full count, so its header still says how many it holds when
  // the cap cuts it short.
  const groupCounts = useMemo(() => {
    const counts = new Map<string, number>();
    for (const h of displayed) counts.set(groupOf(h), (counts.get(groupOf(h)) ?? 0) + 1);
    return counts;
  }, [displayed]);

  const [showAll, setShowAll] = useState(false);
  // Default sort is market_value desc, so the cap surfaces the largest
  // positions.
  const mounted = useMemo(() => (showAll ? ordered : ordered.slice(0, ROW_CAP)), [ordered, showAll]);
  const hiddenCount = ordered.length - mounted.length;

  const group = useMemo<Grouping<HoldingRow> | undefined>(
    () => groupBy === "none" ? undefined : {
      of: groupOf,
      order: (a, b) => a.localeCompare(b),
      header: (key) => (
        <span className="text-xs font-semibold text-muted-foreground">
          {key}
          <span className="ml-2 font-normal">({groupCounts.get(key) ?? 0})</span>
        </span>
      ),
    },
    [groupBy, groupCounts],
  );

  const tableColumns = useMemo(
    () => visibleCols.map((col) => holdingColumn(col, (ticker) => navigate(`/holdings/${encodeURIComponent(ticker)}`))),
    [visibleCols, navigate],
  );

  // Drawer navigation walks the mounted rows in display order.
  const selectedIndex = selectedId ? mounted.findIndex((h) => h.id === selectedId) : -1;
  const selected = selectedIndex >= 0 ? mounted[selectedIndex] : null;
  const step = (i: number) => (mounted[i] ? () => setSelectedId(mounted[i].id) : undefined);

  // ── Render ──────────────────────────────────────────────────────────────────

  return (
    <div className="flex min-h-0 bg-card">
    <TableFrame
      // The page's card is the border; the frame is only the sticky chrome.
      bare
      onChromeResize={setStripHeight}
      className="min-w-0 flex-1 text-sm"
      toolbar={
        <TableFilterBar
          fields={fields}
          conditions={filters}
          onConditionsChange={setFilters}
          matchAll={matchAll}
          onMatchAllChange={setMatchAll}
          search={{ value: search, onChange: setSearch, placeholder: "Search ticker or name…" }}
          count={isLoading ? undefined : displayed.length}
          loading={isLoading}
          noun="position"
          display={{
            groupBy: { value: groupBy, options: GROUP_OPTIONS, onChange: (g) => setGroupBy(g as GroupBy) },
            sort: {
              fields: DISPLAY_COLUMNS,
              primary: { key: sortField, direction: sortDir },
              onPrimary: (next) => { setSortField(next.key as SortField); setSortDir(next.direction); },
            },
            columns: {
              all: DISPLAY_COLUMNS,
              hidden: ALL_HOLDING_COLUMNS.filter((c) => !visibleCols.includes(c)),
              onHiddenChange: (hidden) => setVisibleCols(ALL_HOLDING_COLUMNS.filter((c) => !hidden.includes(c))),
            },
          }}
          actions={
            <>
              {onRefresh && (
                <TableIconButton label="Refresh holdings" onClick={onRefresh} disabled={isRefreshing}>
                  <RefreshCw className={isRefreshing ? "animate-spin" : ""} />
                </TableIconButton>
              )}
              {/* The positions as a spreadsheet in Office — built server-side from
                  the same data the table is showing, not from the loaded rows. */}
              {exportDataset && <ExportToOfficeButton dataset={exportDataset} filters={exportScope} />}
            </>
          }
        />
      }
      footer={!isLoading && hiddenCount > 0 ? (
        <div className="p-2 text-center">
          <Button variant="ghost" size="xs" onClick={() => setShowAll(true)} className="text-muted-foreground hover:text-foreground">
            Show all {ordered.length.toLocaleString()} positions ({hiddenCount.toLocaleString()} more)
          </Button>
        </div>
      ) : undefined}
    >
      <DataTable
        caption="Positions"
        columns={tableColumns}
        rows={mounted}
        rowKey={(h) => h.id}
        sort={{ key: sortField, direction: sortDir }}
        onSortChange={(next) => { if (next) { setSortField(next.key as SortField); setSortDir(next.direction); } }}
        group={group}
        onRowClick={(h) => setSelectedId(h.id === selectedId ? null : h.id)}
        onRowFocus={(h) => { if (selected) setSelectedId(h.id); }}
        activeRowKey={selected?.id ?? null}
        loading={isLoading}
        skeletonRows={6}
        empty="No holdings found."
        noMatch="No holdings match the current filters."
        filtered={Boolean(q) || filters.length > 0}
        stickyHeader
      />
    </TableFrame>

      {/* Sliding detail panel */}
      <div
        className={cn(
          "sticky top-0 h-screen flex-shrink-0 self-start overflow-y-auto border-l transition-[width] duration-200",
          selected ? "w-80" : "w-0"
        )}
      >
        {selected && (
          <HoldingDrawer
            holding={selected}
            headerHeight={stripHeight}
            onClose={() => setSelectedId(null)}
            onPrev={step(selectedIndex - 1)}
            onNext={step(selectedIndex + 1)}
            onFirst={step(0)}
            onLast={step(mounted.length - 1)}
          />
        )}
      </div>
    </div>
  );
}

// ── Columns ───────────────────────────────────────────────────────────────────

/** One column of the table. Sorting is this table's own (sortHoldings, before
 *  the row cap), so the headers are only marked sortable. */
function holdingColumn(col: HoldingColumn, onNavigate: (ticker: string) => void): Column<HoldingRow> {
  const base = { key: col, header: COLUMN_LABELS[col], sortable: true, firstDirection: "desc" as const, numeric: NUMERIC.has(col) };
  switch (col) {
    case "ticker":
      return {
        ...base,
        // Label wins over ticker over description; the ticker link survives as
        // the primary text only when it's what we're printing.
        cell: (h) => {
          const primary = holdingDisplayName(h);
          const subtitle = holdingSubtitle(h);
          return (
            <>
              {h.ticker && primary === h.ticker ? (
                <button
                  onClick={() => onNavigate(h.ticker!)}
                  className="group flex items-center gap-1 rounded text-left focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-primary"
                >
                  <span className="font-medium group-hover:underline">{h.ticker}</span>
                  <ChevronRight size={12} className="opacity-0 group-hover:opacity-50" />
                </button>
              ) : (
                <span className="block max-w-40 truncate font-medium">{primary ?? "—"}</span>
              )}
              {subtitle && <p className="max-w-36 truncate text-xs text-muted-foreground">{subtitle}</p>}
            </>
          );
        },
      };
    case "quantity":
      return { ...base, cell: (h) => h.quantity.toLocaleString(undefined, { maximumFractionDigits: 8 }) };
    case "price":
      return { ...base, cell: (h) => formatCurrency(h.price) };
    case "market_value":
      return { ...base, cellClassName: "font-medium", cell: (h) => formatCurrency(h.market_value) };
    case "cost_basis":
      return { ...base, cellClassName: "text-muted-foreground", cell: (h) => (h.cost_basis != null ? formatCurrency(h.cost_basis) : "—") };
    case "unrealized_gl":
      return {
        ...base,
        cellClassName: (h) => cn("font-medium", glColor(h.unrealized_gl)),
        cell: (h) => <>{h.unrealized_gl >= 0 ? "+" : ""}{formatCurrency(h.unrealized_gl)}</>,
      };
    case "unrealized_gl_pct":
      return {
        ...base,
        cellClassName: (h) => glColor(h.unrealized_gl_pct),
        cell: (h) => <>{h.unrealized_gl_pct >= 0 ? "+" : ""}{h.unrealized_gl_pct.toFixed(2)}%</>,
      };
    case "est_annual_income":
      return { ...base, cell: (h) => (h.est_annual_income != null ? formatCurrency(h.est_annual_income) : "—") };
    case "dividend_yield":
      return { ...base, cell: (h) => (h.dividend_yield != null ? `${h.dividend_yield.toFixed(2)}%` : "—") };
    case "asset_class":
      return { ...base, cellClassName: "text-muted-foreground", cell: (h) => h.asset_class ?? "—" };
  }
}
