/**
 * Risk beside the returns: the portfolio's underwater curve (each day's fall
 * from its running peak) and volatility / drawdown figures for the portfolio
 * and each compared benchmark. Every figure comes from flow-adjusted returns
 * (the backend's RiskMetrics), so a deposit never reads as a recovery.
 */
import { useMemo } from "react";
import { AreaChart, ChartLabel, useChartTheme } from "@/components/charts";
import { EmptyChart } from "@/components/PageState";
import { Table, TableBody, TableCell, TableHead, TableHeader, TableRow } from "@/fog-ui/fog/table";
import { formatDate, formatPercent, moneyColor } from "@/lib/utils";
import type { PortfolioPerformanceData, RiskMetrics } from "@/api/types";

/** Unsigned percent for risk figures: volatility is never negative and a
 * drawdown's minus sign is its own — a "+" would only add noise. */
function formatRiskPct(value: number | null | undefined): string {
  return value == null ? "—" : `${value.toFixed(1)}%`;
}

interface Column {
  key: string;
  label: string;
  twrPct: number | null;
  risk: RiskMetrics;
}

interface Row {
  key: string;
  label: string;
  render: (c: Column) => React.ReactNode;
}

const ROWS: Row[] = [
  {
    key: "twr", label: "Return (TWR)",
    render: (c) => <span className={c.twrPct != null ? moneyColor(c.twrPct) : undefined}>{formatPercent(c.twrPct)}</span>,
  },
  { key: "vol", label: "Volatility (ann.)", render: (c) => formatRiskPct(c.risk.volatility_pct) },
  {
    key: "mdd", label: "Max drawdown",
    render: (c) => <span className={c.risk.max_drawdown?.pct ? "text-negative" : undefined}>{formatRiskPct(c.risk.max_drawdown?.pct)}</span>,
  },
  {
    key: "span", label: "Peak → trough",
    render: (c) => {
      const dd = c.risk.max_drawdown;
      return dd?.peak_date && dd.trough_date ? `${formatDate(dd.peak_date)} → ${formatDate(dd.trough_date)}` : "—";
    },
  },
  {
    key: "recovery", label: "Recovered",
    render: (c) => {
      const dd = c.risk.max_drawdown;
      if (!dd?.trough_date) return "—";
      return dd.recovery_date ? formatDate(dd.recovery_date) : <span className="text-warning">Not recovered</span>;
    },
  },
  { key: "current", label: "Current drawdown", render: (c) => formatRiskPct(c.risk.current_drawdown_pct) },
];

export function RiskPanel({ performance, period }: { performance: PortfolioPerformanceData; period: string }) {
  const theme = useChartTheme();

  const underwater = useMemo(
    () => performance.drawdown_series.map(({ date, pct }) => ({ date, Drawdown: pct })),
    [performance.drawdown_series],
  );

  const columns: Column[] = [
    { key: "portfolio", label: "Portfolio", twrPct: performance.twr_pct, risk: performance.risk },
    ...performance.benchmarks.map((b) => ({ key: b.symbol, label: b.symbol, twrPct: b.twr_pct, risk: b.risk })),
  ];

  return (
    <div className="grid gap-6 lg:grid-cols-[2fr_1fr]">
      <div>
        <ChartLabel>Drawdown from peak ({period})</ChartLabel>
        {underwater.length > 0 ? (
          <AreaChart
            data={underwater}
            series={[{ key: "Drawdown", label: "Drawdown", color: theme.negative }]}
            xKey="date"
            height={160}
            legend={false}
            xTickFormat={(v) => (period === "MAX" ? v.slice(0, 4) : v.slice(0, 7))}
            yFormat={(v) => `${v.toFixed(0)}%`}
            valueFormat={(v) => `${v.toFixed(2)}%`}
            labelFormat={(l) => formatDate(l)}
          />
        ) : (
          <EmptyChart message="Not enough history in this period to measure drawdowns" />
        )}
      </div>

      <div>
        <ChartLabel>Risk ({period})</ChartLabel>
        <Table aria-label="Risk metrics" density="compact" inset={false}>
          <TableHeader>
            <TableRow hover={false}>
              <TableHead scope="col"><span className="sr-only">Metric</span></TableHead>
              {columns.map((c) => (
                <TableHead key={c.key} scope="col" className="text-right">{c.label}</TableHead>
              ))}
            </TableRow>
          </TableHeader>
          <TableBody>
            {ROWS.map((row) => (
              <TableRow key={row.key} hover={false}>
                <TableCell className="text-muted-foreground">{row.label}</TableCell>
                {columns.map((c) => (
                  <TableCell key={c.key} className="text-right tabular-nums">{row.render(c)}</TableCell>
                ))}
              </TableRow>
            ))}
          </TableBody>
        </Table>
      </div>
    </div>
  );
}
