/**
 * One holding over its life in the household: what it's worth, the money
 * that went in and came out, what the price did to it, and what it paid.
 * The market side of the same instrument (price chart, fundamentals, news)
 * lives on /market/:id; this page is about the household's position.
 *
 * Numbers come from GET /market/:id/holding (Valuation::HoldingHistory):
 *   change in value = value − net contributions
 *   total return    = change in value + income
 *
 * A holding nothing prices (history.priced false: a private fund) has no
 * value to show, so the page keeps to the money in and out and the income.
 */
import { useMemo, useState } from "react";
import { useNavigate, useParams } from "react-router-dom";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { CandlestickChart, Plus } from "lucide-react";
import { queries } from "@/api/queries";
import { invalidate } from "@/api/keys";
import type { HoldingHistory } from "@/api/types";
import { PageHeader } from "@/components/layout/PageHeader";
import { StatRibbon, type StatItem } from "@/components/StatRibbon";
import { ErrorState } from "@/components/PageState";
import { EmptyState } from "@/components/ui/empty-state";
import { Skeleton } from "@/components/ui/skeleton";
import { Card, CardContent } from "@/components/ui/card";
import { Button } from "@/components/ui/button";
import { KeyValueTable, type KeyValueRow } from "@/components/ui/key-value-table";
import { Table, TableBody, TableCell, TableHead, TableHeader, TableRow } from "@/fog-ui/fog/table";
import {
  BarChart, ChartCard, ChartLabel, LineChart, SegmentedToggle, TimeframeSelector, useChartTheme, type BuiltinTimeframe,
} from "@/components/charts";
import { InvestmentTransactionTable } from "@/components/InvestmentTransactionTable";
import { AddInvestmentTransactionDrawer } from "@/components/AddInvestmentTransactionDrawer";
import { cn, formatCurrency, formatDate, formatPercent, moneyColor } from "@/lib/utils";
import { incomeMarkers, sliceWindow, type WindowTotals } from "@/lib/holdingWindow";

type Point = HoldingHistory["series"][number];
type Summary = NonNullable<HoldingHistory["summary"]>;

const TIMEFRAMES: BuiltinTimeframe[] = ["6m", "1y", "ytd", "all"];

const VIEWS = [
  { value: "value", label: "Value" },
  { value: "return", label: "Return" },
] as const;
type View = (typeof VIEWS)[number]["value"];

export function HoldingDetail() {
  const { id = "" } = useParams<{ id: string }>();
  const navigate = useNavigate();
  const qc = useQueryClient();
  const [addingTx, setAddingTx] = useState(false);

  const { data, isLoading, error, refetch } = useQuery(queries.securityHolding(id));
  // Shares, cost basis and unrealized G/L: the custodian-resolved position
  // the security page and portfolio show.
  const { data: security } = useQuery(queries.security(id));
  const securityId = data?.id ?? "";
  const { data: transactions = [], isLoading: txLoading } = useQuery({
    ...queries.securityInvestmentTransactions(securityId),
    enabled: !!securityId,
  });

  if (isLoading) return <LoadingState />;
  if (error || !data) return <ErrorState title="Holding not found" onRetry={() => refetch()} />;

  const { history } = data;
  const summary = history.summary;
  const position = security?.position ?? null;
  const { priced } = history;
  // Unpriced, the custodian may still state a total with no price behind it.
  const value = priced ? summary?.value : position?.market_value || null;
  const marketHref = `/market/${encodeURIComponent(id)}`;

  const header = (
    <PageHeader
      title={data.display_name ?? data.name ?? "Holding"}
      subtitle={history.from ? `Held since ${formatDate(firstActivity(history.from))}` : undefined}
      level={2}
      back={{ to: "/investments", label: "Back to investments" }}
      actions={[
        { label: "Add transaction", icon: Plus, onSelect: () => setAddingTx(true) },
        { label: "Market data", icon: CandlestickChart, onSelect: () => navigate(marketHref) },
      ]}
    />
  );

  const drawer = addingTx && (
    <AddInvestmentTransactionDrawer
      securityId={data.id}
      securityTicker={data.ticker}
      securityName={data.name}
      onClose={() => setAddingTx(false)}
      onCreated={() => {
        setAddingTx(false);
        invalidate(qc, queries.securityHolding(id).queryKey);
      }}
    />
  );

  if (!summary) {
    return (
      <div className="flex flex-col">
        {header}
        <div className="p-6">
          <EmptyState
            title={`No history for ${data.ticker || data.name || "this holding"}`}
            description="Nothing in your accounts has held this. Add a transaction, or see its price on the market page."
            action={(
              <Button variant="outline" size="sm" onClick={() => navigate(marketHref)}>
                Open market data
              </Button>
            )}
          />
        </div>
        {drawer}
      </div>
    );
  }

  const stats: StatItem[] = [
    { label: "Value", value: formatCurrency(value, true) },
    { label: "Net Contributions", value: formatCurrency(summary.net_contributions, true) },
    ...(priced ? [{ label: "Change in Value", value: formatCurrency(summary.change_in_value, true), highlight: tone(summary.change_in_value) }] : []),
    { label: "Dividends", value: formatCurrency(summary.income, true) },
    ...(priced ? [{ label: "Total Return", value: formatCurrency(summary.total_return, true), highlight: tone(summary.total_return) }] : []),
    ...(summary.twr_pct != null ? [{ label: "TWR", value: formatPercent(summary.twr_pct), dividerBefore: true }] : []),
    ...(summary.xirr_pct != null ? [{ label: "XIRR (annual)", value: formatPercent(summary.xirr_pct) }] : []),
    ...(position ? [{ label: "Shares", value: position.quantity.toLocaleString(), dividerBefore: true }] : []),
  ];

  return (
    <div className="flex flex-col">
      {header}
      <StatRibbon borderTop={false} stats={stats} />

      <div className="space-y-6 p-4 md:p-6">
        <div className="grid gap-6 lg:grid-cols-[1fr_300px]">
          <div className="min-w-0 space-y-6">
            <HistoryChart series={history.series} incomeEvents={history.income_events} priced={priced} />

            {history.income_by_year.length > 0 && (
              <ChartCard title="Dividends by Year">
                <BarChart
                  data={history.income_by_year.map((row) => ({ year: String(row.year), amount: row.amount }))}
                  series={[{ key: "amount", label: "Dividends" }]}
                  xKey="year"
                  height={180}
                  valueFormat={(v) => formatCurrency(v)}
                  yFormat={(v) => formatCurrency(v, true)}
                />
              </ChartCard>
            )}

            {history.by_account.length > 1 && <AccountsTable rows={history.by_account} priced={priced} />}
          </div>

          <div className="space-y-6">
            <div>
              <ChartLabel>{priced ? "Where the Value Came From" : "Money In and Out"}</ChartLabel>
              <KeyValueTable mutedLabels rows={breakdownRows(summary, priced)} />
            </div>
            <div>
              <ChartLabel>Returns</ChartLabel>
              <KeyValueTable
                mutedLabels
                rows={[
                  { key: "twr", label: "Time-weighted", value: formatPercent(summary.twr_pct) },
                  { key: "twr_ann", label: "Time-weighted, annualized", value: formatPercent(summary.twr_annualized_pct) },
                  { key: "xirr", label: "Money-weighted (XIRR)", value: formatPercent(summary.xirr_pct) },
                  ...(position ? [{ key: "basis", label: "Cost basis", value: formatCurrency(position.cost_basis) }] : []),
                  ...(position && value != null ? [
                    {
                      key: "unrealized", label: "Unrealized G/L", value: formatCurrency(position.unrealized_gl),
                      valueClassName: moneyColor(position.unrealized_gl),
                    },
                  ] : []),
                ]}
              />
              <p className="mt-2 text-caption text-muted-foreground">
                {priced
                  ? "Time-weighted return ignores when money went in, so you can compare it with a benchmark. " +
                    "Money-weighted return counts it: what your dollars actually earned."
                  : "Nothing has reported a price for this holding, so its value over time and its returns aren't known. " +
                    "They appear once your custodian or a market data provider prices it."}
              </p>
            </div>
            {history.by_account.length === 1 && (
              <div>
                <ChartLabel>Account</ChartLabel>
                <KeyValueTable
                  mutedLabels
                  rows={[{ key: "acct", label: history.by_account[0].account_name, value: formatCurrency(value) }]}
                />
              </div>
            )}
          </div>
        </div>

        <div>
          <ChartLabel>Transactions</ChartLabel>
          <Card>
            <CardContent className="p-0">
              <InvestmentTransactionTable
                transactions={transactions}
                isLoading={txLoading}
                showSecurity={false}
                onReprocessed={() => invalidate(qc, queries.securityHolding(id).queryKey)}
              />
            </CardContent>
          </Card>
        </div>
      </div>

      {drawer}
    </div>
  );
}

const VALUE_SERIES = [{ key: "value", label: "Value" }, { key: "net_contributions", label: "Net contributions" }];
const RETURN_SERIES = [{ key: "total_return", label: "Total return" }, { key: "change_in_value", label: "Change in value" }];

/** The value line against the money put in, or the return earned, over a
 *  window sliced client-side from the full history, with a dot on each day
 *  it paid income. Unpriced, only the money put in can be drawn. */
function HistoryChart({ series, incomeEvents, priced }: {
  series: Point[];
  incomeEvents: HoldingHistory["income_events"];
  priced: boolean;
}) {
  const [preset, setPreset] = useState<string>("all");
  const [view, setView] = useState<View>("value");

  const { rows, totals } = useMemo(() => sliceWindow(series, preset), [series, preset]);
  const markers = useMemo(() => incomeMarkers(rows, incomeEvents), [rows, incomeEvents]);
  // Net contributions and dividends keep the colors they have beside the
  // value line when there is no value line.
  const theme = useChartTheme();
  const lines = !priced
    ? [{ key: "net_contributions", label: "Net contributions", color: theme.series[1] }]
    : view === "value" ? VALUE_SERIES : RETURN_SERIES;
  const longSeries = rows.length > 1 && daysBetween(rows[0].date, rows[rows.length - 1].date) > 400;

  return (
    <ChartCard
      title={!priced ? "Net Contributions" : view === "value" ? "Value vs. Net Contributions" : "Return"}
      subtitle={view === "return" && preset !== "all" ? "Earned over the selected period" : undefined}
      control={(
        <div className="flex flex-wrap items-center gap-2">
          {priced && <SegmentedToggle label="Holding chart" options={VIEWS} value={view} onChange={setView} />}
          <TimeframeSelector value={preset} onChange={setPreset} presets={TIMEFRAMES} />
        </div>
      )}
      stats={totals && <WindowStats totals={totals} priced={priced} />}
    >
      {rows.length < 2 ? (
        <EmptyState title="Not enough history in this period." />
      ) : (
        <LineChart
          data={rows}
          series={lines}
          markers={markers}
          markersLabel="Dividends paid"
          markersColor={theme.series[2]}
          showTotal={false}
          xKey="date"
          height={280}
          xTickFormat={(v) => (longSeries ? v.slice(0, 7) : v.slice(5))}
          labelFormat={(v) => formatDate(v)}
          valueFormat={(v) => formatCurrency(v)}
          yFormat={(v) => formatCurrency(v, true)}
        />
      )}
    </ChartCard>
  );
}

function WindowStats({ totals, priced }: { totals: WindowTotals; priced: boolean }) {
  const items = [
    { label: "Contributed", value: totals.contributed, colored: false },
    ...(priced ? [{ label: "Change in value", value: totals.change, colored: true }] : []),
    { label: "Dividends", value: totals.income, colored: false },
    ...(priced ? [{ label: "Total return", value: totals.change + totals.income, colored: true }] : []),
  ];
  return (
    <div className="grid grid-cols-2 gap-x-6 gap-y-2 px-4 py-3 sm:grid-cols-4">
      {items.map((item) => (
        <div key={item.label} className="min-w-0">
          <p className="text-caption text-muted-foreground">{item.label}</p>
          <p className={cn("text-sm font-semibold tabular-nums", item.colored && moneyColor(item.value))}>
            {formatCurrency(item.value)}
          </p>
        </div>
      ))}
    </div>
  );
}

function AccountsTable({ rows, priced }: { rows: HoldingHistory["by_account"]; priced: boolean }) {
  return (
    <div>
      <ChartLabel>By Account</ChartLabel>
      <Card className="overflow-hidden">
        <CardContent className="p-0">
          <Table scroll={false}>
            <TableHeader>
              <TableRow hover={false}>
                <TableHead scope="col">Account</TableHead>
                <TableHead scope="col" className="text-right">Value</TableHead>
                <TableHead scope="col" className="text-right">Net contributions</TableHead>
                <TableHead scope="col" className="text-right">Change in value</TableHead>
                <TableHead scope="col" className="text-right">Dividends</TableHead>
              </TableRow>
            </TableHeader>
            <TableBody>
              {rows.map((row) => (
                <TableRow key={row.account_id} hover={false}>
                  <TableCell className="font-medium">{row.account_name}</TableCell>
                  <TableCell className="text-right tabular-nums">{formatCurrency(priced ? row.value : null)}</TableCell>
                  <TableCell className="text-right tabular-nums">{formatCurrency(row.net_contributions)}</TableCell>
                  <TableCell className={cn("text-right tabular-nums", priced && moneyColor(row.change_in_value))}>
                    {formatCurrency(priced ? row.change_in_value : null)}
                  </TableCell>
                  <TableCell className="text-right tabular-nums">{formatCurrency(row.income)}</TableCell>
                </TableRow>
              ))}
            </TableBody>
          </Table>
        </CardContent>
      </Card>
    </div>
  );
}

/** From what was there at the start, through each kind of money in and out,
 *  to today's value and the return on top of the money. */
function breakdownRows(s: Summary, priced: boolean): KeyValueRow[] {
  const optional = (key: string, label: string, value: number, sign = 1): KeyValueRow[] =>
    value === 0 ? [] : [{ key, label, value: formatCurrency(sign * value) }];
  const strong = "font-semibold text-foreground";

  return [
    ...optional("carried", "Already held when history begins", s.carried_in),
    { key: "purchases", label: "Purchases", value: formatCurrency(s.purchases) },
    ...optional("tin", "Transferred in", s.transfers_in),
    { key: "sales", label: "Sales", value: formatCurrency(-s.sales) },
    ...optional("tout", "Transferred out", s.transfers_out, -1),
    ...optional("other", "Conversions & corrections", s.other_flows),
    { key: "net", label: <span className={strong}>Net contributions</span>, value: formatCurrency(s.net_contributions), valueClassName: strong },
    ...(priced ? [
      {
        key: "change", label: "Change in value", value: formatCurrency(s.change_in_value),
        valueClassName: moneyColor(s.change_in_value),
      },
      { key: "value", label: <span className={strong}>Value today</span>, value: formatCurrency(s.value), valueClassName: strong },
    ] : []),
    { key: "income", label: "Dividends received", value: formatCurrency(s.income) },
    ...(priced ? [{
      key: "total", label: <span className={strong}>Total return</span>, value: formatCurrency(s.total_return),
      valueClassName: cn("font-semibold", moneyColor(s.total_return)),
    }] : []),
  ];
}

/** The series starts the day before the first activity (its zero baseline). */
function firstActivity(baseline: string): string {
  const d = new Date(`${baseline}T00:00:00`);
  d.setDate(d.getDate() + 1);
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, "0")}-${String(d.getDate()).padStart(2, "0")}`;
}

function daysBetween(a: string, b: string): number {
  return (Date.parse(b) - Date.parse(a)) / 86_400_000;
}

function tone(n: number): "positive" | "negative" | undefined {
  if (n > 0) return "positive";
  if (n < 0) return "negative";
  return undefined;
}

function LoadingState() {
  return (
    <div className="flex flex-col">
      <div className="flex h-14 items-center border-b px-6"><Skeleton className="h-5 w-40" /></div>
      <div className="h-12 animate-pulse border-b bg-muted/40" />
      <div className="space-y-6 p-6">
        <div className="grid gap-6 lg:grid-cols-[1fr_300px]">
          <Skeleton className="h-80 rounded-xl" />
          <div className="space-y-4">
            <Skeleton className="h-64 rounded-xl" />
            <Skeleton className="h-32 rounded-xl" />
          </div>
        </div>
      </div>
    </div>
  );
}
