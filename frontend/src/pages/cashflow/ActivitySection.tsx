import { useQuery } from "@tanstack/react-query";
import { useNavigate } from "react-router-dom";
import { queries } from "@/api/queries";
import { PageHeader } from "@/components/layout/PageHeader";
import { ErrorState } from "@/components/PageState";
import { StatRibbon } from "@/components/StatRibbon";
import { Skeleton } from "@/components/ui/skeleton";
import { ChartLabel, LineChart, BarChart } from "@/components/charts";
import { cn, formatCurrency, moneyColor } from "@/lib/utils";
import { DataTable, type Column } from "@/fog-ui/fog/data-table";

const TXN_FILTER_KEY = "txn_filters:/transactions";

export function ActivitySection() {
  const navigate = useNavigate();
  const { data, isLoading, refetch } = useQuery(queries.cashflowActivity());

  if (isLoading) return (
    <div className="flex flex-col">
      <div className="h-14 border-b" />
      <Skeleton className="h-12 rounded-none border-b bg-muted/40" />
      <div className="space-y-6 p-6">
        <Skeleton className="h-48 rounded-xl" />
        <Skeleton className="h-64 rounded-xl" />
      </div>
    </div>
  );
  if (!data) return <ErrorState title="Failed to load activity" onRetry={() => refetch()} />;

  const { days, total_spend, total_income, net } = data;
  const netPositive = net >= 0;

  function goToDate(date: string) {
    const filter = [{ _key: 1, field: "transaction_date", operator: "equals", value: date }];
    sessionStorage.setItem(TXN_FILTER_KEY, JSON.stringify(filter));
    navigate("/transactions");
  }

  const chartData = days.map((d) => ({
    date: d.date,
    spend: d.spend,
    income: d.income,
    net: +(d.income - d.spend).toFixed(2),
  }));

  return (
    <div className="flex flex-col">
      <PageHeader title="Activity" subtitle="past 30 days" />

      <StatRibbon borderTop={false} stats={[
        { label: "Spend",  value: formatCurrency(total_spend, true) },
        { label: "Income", value: formatCurrency(total_income, true) },
        { label: "Net",    value: formatCurrency(net, true), highlight: netPositive ? "positive" : "negative" },
      ]} />

      <div className="space-y-8 p-6">
        <div>
          <ChartLabel>Daily Spend &amp; Income</ChartLabel>
          <LineChart
            data={chartData}
            series={[{ key: "spend", label: "Spend" }, { key: "income", label: "Income" }]}
            xKey="date"
            height={220}
            dots
            onSelect={(d) => goToDate(d.x)}
          />
        </div>

        <div>
          <ChartLabel>Daily Net</ChartLabel>
          <BarChart
            data={chartData}
            series={[{ key: "net", label: "Net" }]}
            xKey="date"
            height={140}
            diverging
            onSelect={(d) => goToDate(d.x)}
          />
        </div>

        <div>
          <ChartLabel>Daily Breakdown</ChartLabel>
          <DataTable
            caption="Daily breakdown"
            columns={[
              {
                key: "date",
                header: "Date",
                cell: (d) => (
                  <button onClick={() => goToDate(d.date)}
                    className="rounded text-primary hover:underline tabular-nums focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-primary">
                    {d.date}
                  </button>
                ),
              },
              { key: "income", header: "Income", numeric: true, cell: (d) => (d.income > 0 ? formatCurrency(d.income) : <span className="opacity-30">—</span>) },
              { key: "spend", header: "Spend", numeric: true, cell: (d) => (d.spend > 0 ? formatCurrency(d.spend) : <span className="opacity-30">—</span>) },
              {
                key: "net",
                header: "Net",
                numeric: true,
                cellClassName: (d) => cn("font-medium", moneyColor(d.income - d.spend)),
                cell: (d) => `${d.income - d.spend >= 0 ? "+" : ""}${formatCurrency(d.income - d.spend)}`,
              },
            ] satisfies Column<(typeof days)[number]>[]}
            rows={[...days].reverse().filter((d) => d.spend > 0 || d.income > 0)}
            rowKey={(d) => d.date}
            empty="No spending or income in the past 30 days."
            inset={false}
          />
        </div>
      </div>
    </div>
  );
}
