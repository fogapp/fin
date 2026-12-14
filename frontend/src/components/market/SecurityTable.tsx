/**
 * Compact quote table for the Market overview's holdings and watchlist
 * sections: name, 30-day trend, price, day and YTD change, and (for
 * holdings) value and portfolio weight. Rows open the security's detail
 * pane. Columns drop away as the table's container narrows, so it needs
 * no viewport breakpoints — the overview pane's width depends on the list
 * column and the app sidebar, not the window.
 */
import { InstrumentClassChip, StalenessBadge } from "@/components/MarketBadges";
import { TrendSparkline } from "./TrendSparkline";
import { ChangePct } from "./ChangePct";
import { formatCurrency, formatDate } from "@/lib/utils";
import { DataTable, type Column } from "@/fog-ui/fog/data-table";
import { priceSourceLabel } from "@/lib/marketData";
import type { SecuritySummary } from "@/api/types";

interface Props {
  securities: SecuritySummary[];
  onSelect: (param: string) => void;
  /** Adds the Value and Weight columns; weight is against this total. */
  holdingsTotal?: number;
  "aria-label"?: string;
}

/** Detail-route param: ticker when present, else the id. */
function securityParam(s: SecuritySummary): string {
  return s.ticker ?? s.id;
}

// The overview's quiet caps label, on every header.
const HEAD = "text-tiny uppercase tracking-wider";

function columns(holdingsTotal: number | undefined): Column<SecuritySummary>[] {
  const cols: Column<SecuritySummary>[] = [
    {
      key: "name",
      header: "Name",
      truncate: true,
      headerClassName: HEAD,
      cell: (s) => (
        <>
          <span className="flex items-center gap-1.5 font-medium leading-tight">
            <span className="truncate">{s.ticker ?? s.name ?? "—"}</span>
            <InstrumentClassChip instrumentClass={s.instrument_class} />
            <StalenessBadge price={s.latest_price} instrumentClass={s.instrument_class} />
          </span>
          {s.ticker && s.name && (
            <span className="block truncate text-caption leading-tight text-muted-foreground">{s.name}</span>
          )}
        </>
      ),
    },
    {
      key: "spark",
      header: "30d",
      hideBelow: "md",
      className: "w-20",
      headerClassName: HEAD,
      cell: (s) => (s.spark.length > 1 ? <TrendSparkline data={s.spark} /> : null),
    },
    {
      key: "price",
      header: "Price",
      numeric: true,
      className: "w-24",
      headerClassName: HEAD,
      cellClassName: "text-xs",
      cell: (s) => (
        <span title={s.latest_price ? `${priceSourceLabel(s.latest_price.source)} · ${formatDate(s.latest_price.date)}` : undefined}>
          {s.latest_price ? formatCurrency(s.latest_price.close) : "—"}
        </span>
      ),
    },
    {
      key: "day",
      header: "Day",
      numeric: true,
      className: "w-20",
      headerClassName: HEAD,
      cell: (s) => <ChangePct value={s.day_change_pct} className="text-xs font-medium" />,
    },
    {
      key: "ytd",
      header: "YTD",
      numeric: true,
      hideBelow: "sm",
      className: "w-20",
      headerClassName: HEAD,
      cell: (s) => <ChangePct value={s.ytd_change_pct} className="text-xs" />,
    },
  ];
  if (holdingsTotal == null) return cols;
  return [
    ...cols,
    {
      key: "value",
      header: "Value",
      numeric: true,
      className: "w-24",
      headerClassName: HEAD,
      cellClassName: "text-xs",
      cell: (s) => formatCurrency(s.market_value, true),
    },
    {
      key: "weight",
      header: "Weight",
      numeric: true,
      hideBelow: "lg",
      className: "w-20",
      headerClassName: HEAD,
      cellClassName: "text-xs text-muted-foreground",
      cell: (s) => (holdingsTotal > 0 ? `${((s.market_value / holdingsTotal) * 100).toFixed(1)}%` : "—"),
    },
  ];
}

export function SecurityTable({ securities, onSelect, holdingsTotal, "aria-label": ariaLabel }: Props) {
  return (
    <DataTable
      caption={ariaLabel ?? "Securities"}
      columns={columns(holdingsTotal)}
      rows={securities}
      rowKey={(s) => s.id}
      onRowClick={(s) => onSelect(securityParam(s))}
      fixed
    />
  );
}
