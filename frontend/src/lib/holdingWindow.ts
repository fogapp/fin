/** Slicing a holding's running totals (Valuation::HoldingHistory's series)
 *  to a chart window. */
import { timeframeRange, type BuiltinTimeframe } from "@/components/charts/timeframe";
import type { ChartMarker } from "@/components/charts";
import type { HoldingHistory } from "@/api/types";
import { formatDate } from "@/lib/utils";

type Point = HoldingHistory["series"][number];

export interface WindowTotals {
  contributed: number;
  change: number;
  income: number;
}

type ChartRowData = Point & { total_return: number; change_in_value: number };

/** The window's rows, with the return lines rebased to its start so the
 *  chart's last point and the window stats agree. The baseline is the last
 *  point on or before the window's first day. */
export function sliceWindow(series: Point[], preset: string): { rows: ChartRowData[]; totals: WindowTotals | null } {
  if (series.length === 0) return { rows: [], totals: null };

  const { from } = timeframeRange(preset as BuiltinTimeframe);
  let startIndex = 0;
  if (from) {
    const firstInside = series.findIndex((p) => p.date >= from);
    startIndex = firstInside === -1 ? series.length - 1 : Math.max(0, firstInside - 1);
  }
  const base = series[startIndex];
  const rows = series.slice(startIndex).map((p) => {
    const change = (p.value - base.value) - (p.net_contributions - base.net_contributions);
    return { ...p, change_in_value: round2(change), total_return: round2(change + p.income - base.income) };
  });
  const last = rows[rows.length - 1];
  return {
    rows,
    totals: {
      contributed: last.net_contributions - base.net_contributions,
      change: last.change_in_value,
      income: last.income - base.income,
    },
  };
}

/** Each income payment as a chart marker, on the first row at or after its
 *  day — older rows are weekly, each the last of its week, so a payment
 *  lands on the point whose running total first includes it. Payments up to
 *  the first row are the window's baseline, as in sliceWindow. */
export function incomeMarkers(rows: { date: string }[], events: HoldingHistory["income_events"]): ChartMarker[] {
  if (rows.length === 0) return [];

  const markers: ChartMarker[] = [];
  let i = 0;
  for (const event of events) {
    if (event.date <= rows[0].date) continue;
    while (i < rows.length && rows[i].date < event.date) i += 1;
    if (i === rows.length) break;
    markers.push({ x: rows[i].date, label: `Dividend paid ${formatDate(event.date)}`, value: event.amount });
  }
  return markers;
}

function round2(n: number): number {
  return Math.round(n * 100) / 100;
}
