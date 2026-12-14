import { useState } from "react";
import { useNavigate } from "react-router-dom";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { queries } from "@/api/queries";
import { InvestmentLotsEditor } from "@/components/InvestmentLotsEditor";
import { PageHeader } from "@/components/layout/PageHeader";
import { ErrorState } from "@/components/PageState";
import { StatRibbon } from "@/components/StatRibbon";
import { Card, CardContent } from "@/components/ui/card";
import { Badge } from "@/components/ui/badge";
import { Segmented } from "@/components/ui/segmented";
import { holdingDisplayName, holdingHref, holdingSubtitle } from "@/components/holdings/types";
import { formatCurrency, cn, moneyColor } from "@/lib/utils";
import { SectionLoading } from "./SectionLayout";
import type { CostBasisLot, CostBasisPosition } from "@/api/types";
import { invalidate, keys } from "@/api/keys";
import { DataTable, type Column } from "@/fog-ui/fog/data-table";

type Filter = "all" | "complete" | "gaps";

function StatusBadge({ status }: { status: CostBasisPosition["status"] }) {
  if (status === "complete") {
    return <Badge variant="success">Complete</Badge>;
  }
  if (status === "partial") {
    return <Badge className="bg-warning/15 text-warning">Partial</Badge>;
  }
  return <Badge className="bg-muted text-muted-foreground">Unknown</Badge>;
}

function CoverageCell({ position }: { position: CostBasisPosition }) {
  const { current_quantity, net_quantity, status } = position;
  if (status === "unknown" || current_quantity < 0.0001) return <span className="text-muted-foreground">—</span>;
  const covered = Math.min(net_quantity, current_quantity);
  const pct = current_quantity > 0 ? Math.round((covered / current_quantity) * 100) : 0;
  const clamped = Math.max(0, Math.min(100, pct));
  return (
    <div className="flex items-center gap-2 justify-end">
      <div className="h-1.5 w-16 rounded-full bg-muted overflow-hidden">
        <div
          className={cn("h-full rounded-full", clamped >= 100 ? "bg-positive" : clamped > 50 ? "bg-warning" : "bg-negative")}
          style={{ width: `${clamped}%` }}
        />
      </div>
      <span className="w-10 text-right tabular-nums">{clamped}%</span>
    </div>
  );
}

export function CostBasisSection() {
  const navigate = useNavigate();
  const qc = useQueryClient();
  const { data, isLoading, refetch } = useQuery(queries.costBasis());
  const { data: accounts = [] } = useQuery(queries.accounts());
  const [filter, setFilter] = useState<Filter>("all");
  // Local lot overrides so the expanded editor stays responsive without a full refetch
  const [lotOverrides, setLotOverrides] = useState<Map<string, CostBasisLot[]>>(new Map());

  if (isLoading) return <SectionLoading />;
  if (!data) return <ErrorState title="Failed to load cost basis" onRetry={() => refetch()} />;

  const { summary, positions } = data;

  const filtered = positions.filter((p) => {
    if (filter === "complete") return p.status === "complete";
    if (filter === "gaps") return p.status === "partial" || p.status === "unknown";
    return true;
  });

  const filterTabs = [
    { value: "all" as const,      label: "All",      count: summary.total_positions },
    { value: "complete" as const, label: "Complete", count: summary.complete },
    { value: "gaps" as const,     label: "Gaps",     count: summary.partial + summary.unknown },
  ];

  function handleLotsChanged(securityId: string, lots: CostBasisLot[]) {
    setLotOverrides((prev) => new Map(prev).set(securityId, lots));
    invalidate(qc, keys.costBasis, queries.investmentLots(securityId).queryKey, keys.portfolio);
  }

  const columns: Column<CostBasisPosition>[] = [
    {
      key: "security",
      header: "Security",
      cell: (p) => {
        const name = (
          <>
            <p className="max-w-40 truncate font-medium">{holdingDisplayName(p) ?? "—"}</p>
            <p className="max-w-40 truncate text-xs text-muted-foreground">{holdingSubtitle(p)}</p>
          </>
        );
        const href = holdingHref(p);
        return href ? (
          <button
            type="button"
            onClick={() => navigate(href)}
            className="block w-fit rounded text-left hover:underline focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-primary"
          >
            {name}
          </button>
        ) : (
          <div className="w-fit">{name}</div>
        );
      },
    },
    { key: "quantity", header: "Quantity", numeric: true, cell: (p) => p.current_quantity.toLocaleString() },
    { key: "value", header: "Market Value", numeric: true, cellClassName: "font-medium", cell: (p) => formatCurrency(p.current_value) },
    {
      key: "basis",
      header: "Cost Basis",
      numeric: true,
      cellClassName: "text-muted-foreground",
      cell: (p) => (p.computed_cost_basis !== null ? formatCurrency(p.computed_cost_basis) : "—"),
    },
    {
      key: "gl",
      header: "Unrealized G/L",
      numeric: true,
      cellClassName: (p) => (p.unrealized_gl === null ? "text-muted-foreground" : moneyColor(p.unrealized_gl)),
      cell: (p) => (p.unrealized_gl !== null ? formatCurrency(p.unrealized_gl) : "—"),
    },
    { key: "coverage", header: "Coverage", align: "right", cell: (p) => <CoverageCell position={p} /> },
    { key: "status", header: "Status", align: "right", cell: (p) => <StatusBadge status={p.status} /> },
  ];

  return (
    <div className="flex flex-col">
      <PageHeader title="Cost Basis" />

      <StatRibbon borderTop={false} stats={[
        { label: "Total Positions",     value: String(summary.total_positions) },
        { label: "Complete",            value: String(summary.complete), highlight: summary.complete > 0 ? "positive" : undefined },
        { label: "Partial / Unknown",   value: String(summary.partial + summary.unknown), highlight: (summary.partial + summary.unknown) > 0 ? "negative" : undefined },
        { label: "Known Cost Basis",    value: formatCurrency(summary.known_cost_basis, true) },
      ]} />

      <div className="space-y-4 p-6">
        <Segmented<Filter> value={filter} onChange={setFilter} options={filterTabs} />

        <Card>
          <CardContent className="p-0">
            <DataTable
              caption="Cost basis by position"
              columns={columns}
              rows={filtered}
              rowKey={(p) => p.security_id}
              detail={(p) => (
                <InvestmentLotsEditor
                  securityId={p.security_id}
                  lots={lotOverrides.get(p.security_id) ?? p.lots}
                  accounts={accounts}
                  onChanged={(next) => handleLotsChanged(p.security_id, next)}
                />
              )}
              empty="No positions found"
              filtered={filter !== "all"}
              noMatch={filter === "complete" ? "No positions with complete cost basis data" : "No positions with coverage gaps — great!"}
              tableClassName="min-w-[700px]"
            />
          </CardContent>
        </Card>
      </div>
    </div>
  );
}
