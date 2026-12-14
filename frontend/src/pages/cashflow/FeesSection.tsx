import { useMemo, useState } from "react";
import { keepPreviousData, useQuery } from "@tanstack/react-query";
import { useNavigate } from "react-router-dom";
import { Receipt, X } from "lucide-react";
import { queries } from "@/api/queries";
import type { FeeItem, FeeKindSummary } from "@/api/types";
import { PageHeader } from "@/components/layout/PageHeader";
import { ErrorState } from "@/components/PageState";
import { StatRibbon } from "@/components/StatRibbon";
import { Badge } from "@/components/ui/badge";
import { Button } from "@/components/ui/button";
import { EmptyState } from "@/components/ui/empty-state";
import { Skeleton } from "@/components/ui/skeleton";
import { BarChart, ChartCard, ChartLabel, TimeframeSelector, type Timeframe } from "@/components/charts";
import { DataTable, type Column } from "@/fog-ui/fog/data-table";
import { cn, formatCurrency, formatDate } from "@/lib/utils";

// ── Fees ──────────────────────────────────────────────────────────────────────
// Fees hide in statements: a 3% foreign transaction line under a purchase, an
// overdraft charge two weeks before anyone looks, interest on a card balance,
// an advisory fee taken inside a brokerage account. This section pulls them
// from both ledgers (GET /fees, Fees::Report) so they read as one number, says
// which ones a household can usually avoid, and links each back to its row.

const GROUP_SERIES = [
  { key: "banking",   label: "Bank & card" },
  { key: "interest",  label: "Interest" },
  { key: "investing", label: "Investing" },
];

export function FeesSection({ timeframe }: { timeframe: Timeframe }) {
  const navigate = useNavigate();
  const { from, to } = timeframe;
  const { data, isLoading, error, refetch, isPlaceholderData } = useQuery({
    ...queries.fees({ from, to }),
    placeholderData: keepPreviousData,
  });
  const [kindFilter, setKindFilter] = useState<string | null>(null);

  const items = useMemo(
    () => (data?.items ?? []).filter((i) => !kindFilter || i.kind === kindFilter),
    [data, kindFilter],
  );

  const header = (
    <PageHeader title="Fees" sticky>
      <TimeframeSelector value={timeframe.preset} onChange={timeframe.setPreset} timeframe={timeframe} />
    </PageHeader>
  );

  if (isLoading) {
    return (
      <div className="flex flex-col">
        {header}
        <div className="space-y-6 p-6">
          <Skeleton className="h-48 rounded-xl" />
          <Skeleton className="h-64 rounded-xl" />
        </div>
      </div>
    );
  }
  if (error || !data) {
    return (
      <div className="flex flex-col">
        {header}
        <ErrorState title="Failed to load fees" onRetry={() => refetch()} />
      </div>
    );
  }

  const { totals } = data;
  const months = Math.max(1, data.monthly.length);
  const kindLabel = data.by_kind.find((k) => k.kind === kindFilter)?.label;

  const openItem = (item: FeeItem) =>
    navigate(item.source === "cash" ? `/transactions/${item.id}` : "/investments#section=transactions");

  return (
    <div className="flex flex-col">
      {header}

      <StatRibbon borderTop={false} stats={[
        { label: "Fees paid", value: formatCurrency(totals.net), highlight: totals.net > 0 ? "negative" : undefined },
        { label: "Avoidable", value: formatCurrency(totals.avoidable) },
        { label: "Refunded", value: formatCurrency(totals.refunded) },
        { label: "Per month", value: formatCurrency(totals.net / months) },
        { label: "Charges", value: String(totals.count) },
      ]} />

      <div className={cn("space-y-6 p-6", isPlaceholderData && "opacity-50 transition-opacity")}>
        {data.by_kind.length === 0 ? (
          <EmptyState
            icon={Receipt}
            title="No fees in this period"
            description="Fin looks for bank and card fees, interest charges, and fees taken inside investment accounts. A transaction filed under a category named Fees counts too."
          />
        ) : (
          <>
            <ChartCard title="Fees by month" subtitle="Net of refunds">
              <BarChart
                data={data.monthly}
                xKey="month"
                series={GROUP_SERIES}
                stacked
                height={200}
                yFormat={(v) => formatCurrency(v, true)}
                valueFormat={(v) => formatCurrency(v)}
                xTickFormat={(m) => m.slice(2).replace("-", "/")}
              />
            </ChartCard>

            <div className="grid gap-6 lg:grid-cols-[1fr_300px]">
              <div className="min-w-0">
                <ChartLabel>What you paid for</ChartLabel>
                <KindTable rows={data.by_kind} active={kindFilter} onSelect={setKindFilter} />
              </div>
              <div className="min-w-0">
                <ChartLabel>By account</ChartLabel>
                <DataTable
                  caption="Fees by account"
                  columns={[
                    { key: "account", header: "Account", truncate: true, cell: (r) => r.account_name ?? "Unknown account" },
                    { key: "total", header: "Total", numeric: true, cell: (r) => formatCurrency(r.total) },
                  ] satisfies Column<(typeof data.by_account)[number]>[]}
                  rows={data.by_account}
                  rowKey={(r) => r.account_id ?? "none"}
                  inset={false}
                />
              </div>
            </div>

            <div>
              <div className="flex items-center justify-between gap-3">
                <ChartLabel>{kindLabel ?? "Every fee"}</ChartLabel>
                {kindFilter && (
                  <Button size="xs" variant="outline" onClick={() => setKindFilter(null)}>
                    <X size={12} /> Show all fees
                  </Button>
                )}
              </div>
              <DataTable
                caption="Fee transactions"
                columns={[
                  { key: "date", header: "Date", className: "w-28", cell: (i) => formatDate(i.date) },
                  {
                    key: "description",
                    header: "Description",
                    truncate: true,
                    cell: (i) => (
                      <span>
                        {i.description}
                        {i.security_ticker && <span className="ml-2 text-muted-foreground">{i.security_ticker}</span>}
                      </span>
                    ),
                  },
                  { key: "kind", header: "Type", hideBelow: "lg", cell: (i) => i.label },
                  { key: "account", header: "Account", hideBelow: "md", truncate: true, cell: (i) => i.account_name ?? "—" },
                  {
                    key: "amount",
                    header: "Amount",
                    numeric: true,
                    cellClassName: (i) => (i.refund ? "text-positive" : undefined),
                    cell: (i) => (i.refund ? `+${formatCurrency(-i.amount)}` : formatCurrency(i.amount)),
                  },
                ] satisfies Column<FeeItem>[]}
                rows={items}
                rowKey={(i) => `${i.source}-${i.id}-${i.kind}`}
                onRowClick={openItem}
                empty="No fees of this type in the period."
                inset={false}
              />
              {data.items_truncated && (
                <p className="mt-2 text-caption text-muted-foreground">Showing the 500 most recent fees. The totals cover the whole period.</p>
              )}
            </div>
          </>
        )}
      </div>
    </div>
  );
}

function KindTable({ rows, active, onSelect }: {
  rows: FeeKindSummary[];
  active: string | null;
  onSelect: (kind: string | null) => void;
}) {
  return (
    <DataTable
      caption="Fees by type"
      columns={[
        {
          key: "kind",
          header: "Type",
          cell: (k) => (
            <div className="min-w-0 py-0.5">
              <div className="flex flex-wrap items-center gap-2">
                <span className="font-medium">{k.label}</span>
                {k.avoidable && <Badge variant="destructive">Avoidable</Badge>}
              </div>
              {k.hint && <p className="mt-0.5 whitespace-normal text-caption text-muted-foreground">{k.hint}</p>}
            </div>
          ),
        },
        { key: "count", header: "Charges", numeric: true, hideBelow: "md", cell: (k) => k.count },
        { key: "last", header: "Last charged", hideBelow: "lg", cell: (k) => formatDate(k.last_date) },
        { key: "total", header: "Total", numeric: true, cell: (k) => formatCurrency(k.total) },
      ] satisfies Column<FeeKindSummary>[]}
      rows={rows}
      rowKey={(k) => k.kind}
      activeRowKey={active}
      onRowClick={(k) => onSelect(active === k.kind ? null : k.kind)}
      inset={false}
    />
  );
}
