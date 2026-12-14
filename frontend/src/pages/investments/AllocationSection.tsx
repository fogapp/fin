import { useMemo, useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { AlertTriangle, Plus, Scale, X } from "lucide-react";
import { api } from "@/api/client";
import { queries } from "@/api/queries";
import { invalidate, keys } from "@/api/keys";
import type { AllocationClass, AllocationData, RebalanceLot, RebalancePlan, RebalanceTrade } from "@/api/types";
import { PageHeader } from "@/components/layout/PageHeader";
import { ErrorState } from "@/components/PageState";
import { StatRibbon } from "@/components/StatRibbon";
import { Badge } from "@/components/ui/badge";
import { Button } from "@/components/ui/button";
import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";
import { useConfirm } from "@/components/ui/confirm";
import { EmptyState } from "@/components/ui/empty-state";
import { Field, FieldError } from "@/components/ui/field";
import { Input } from "@/components/ui/input";
import { Skeleton } from "@/components/ui/skeleton";
import { toast } from "@/components/ui/toast";
import { DataTable, type Column } from "@/fog-ui/fog/data-table";
import { Table, TableBody, TableCell, TableHead, TableHeader, TableRow } from "@/fog-ui/fog/table";
import { cn, formatCurrency, formatDate, moneyColor } from "@/lib/utils";
import { SectionLoading } from "./SectionLayout";

// Investments → Allocation: the household's target mix, each asset class's
// drift from it, and a tax-aware rebalance suggestion. Asset classes are the
// ones the dashboard's allocation widget shows (the holdings' own asset class,
// blank as "Other"), over the portfolio's current positions — so bank cash
// and real estate aren't part of the mix. The plan is advice: Fin never trades.

/** A share of the portfolio, unsigned: "62.5%". */
function share(pct: number | null | undefined): string {
  return pct == null ? "—" : `${pct.toFixed(1)}%`;
}

/** Drift in percentage points, signed: "+4.2 pts". */
function points(pct: number | null | undefined): string {
  if (pct == null) return "—";
  return `${pct > 0 ? "+" : ""}${pct.toFixed(1)} pts`;
}

export function AllocationSection() {
  const { data, isLoading, isError, refetch } = useQuery(queries.allocation());

  if (isLoading) return <SectionLoading />;
  if (isError || !data) return <ErrorState title="Failed to load allocation" onRetry={() => refetch()} />;

  return (
    <div className="flex flex-col">
      <PageHeader title="Allocation" subtitle="Advice only: Fin never places trades." />
      <StatRibbon borderTop={false} stats={[
        { label: "Invested", value: formatCurrency(data.total_value, true) },
        { label: "Classes", value: String(data.classes.length) },
        {
          label: "Outside band",
          value: data.targets_set ? String(data.out_of_band_count) : "—",
          highlight: data.out_of_band_count > 0 ? "negative" : undefined,
        },
        { label: "Drift band", value: `±${data.drift_band_pct} pts` },
      ]} />

      <div className="space-y-4 p-6">
        {/* Keyed on the saved mix, so a save or clear restarts the draft from it. */}
        <TargetEditor key={JSON.stringify(data.targets)} data={data} />
        <DriftCard data={data} />
        {data.targets_set && <PlanCard />}
      </div>
    </div>
  );
}

// ── Target editor ────────────────────────────────────────────────────────────

interface DraftRow { asset_class: string; pct: string }

function initialRows(data: AllocationData): DraftRow[] {
  const targets = new Map(data.targets.map((t) => [t.asset_class, t.target_pct]));
  // Every class held or targeted gets a row, so a target for a class the
  // household doesn't hold yet (say, bonds) can still be entered.
  const names = [...data.targets.map((t) => t.asset_class), ...data.classes.map((c) => c.asset_class)];
  return [...new Set(names)].map((name) => {
    const pct = targets.get(name);
    return { asset_class: name, pct: pct == null ? "" : String(pct) };
  });
}

export function TargetEditor({ data }: { data: AllocationData }) {
  const qc = useQueryClient();
  const confirm = useConfirm();
  const [rows, setRows] = useState<DraftRow[]>(() => initialRows(data));
  const [band, setBand] = useState(String(data.drift_band_pct));
  const [newClass, setNewClass] = useState("");
  const [error, setError] = useState("");

  const total = rows.reduce((sum, r) => sum + (Number(r.pct) || 0), 0);
  const balanced = Math.abs(total - 100) <= 0.05;

  const save = useMutation({
    mutationFn: () =>
      api.put<AllocationData>("/allocation/targets", {
        targets: rows
          .filter((r) => r.pct.trim() !== "")
          .map((r) => ({ asset_class: r.asset_class, target_pct: Number(r.pct) })),
        drift_band_pct: Number(band),
      }),
    onSuccess: () => {
      setError("");
      invalidate(qc, keys.allocation);
      toast.success("Targets saved");
    },
    onError: (err: Error) => setError(err.message),
  });

  const clear = useMutation({
    mutationFn: () => api.delete<AllocationData>("/allocation/targets"),
    onSuccess: () => {
      setRows((prev) => prev.map((r) => ({ ...r, pct: "" })));
      invalidate(qc, keys.allocation);
      toast.success("Targets cleared");
    },
  });

  const setPct = (i: number, pct: string) =>
    setRows((prev) => prev.map((r, j) => (j === i ? { ...r, pct } : r)));

  const addClass = () => {
    const name = newClass.trim();
    if (!name || rows.some((r) => r.asset_class.toLowerCase() === name.toLowerCase())) return;
    setRows((prev) => [...prev, { asset_class: name, pct: "" }]);
    setNewClass("");
  };

  const held = new Set(data.classes.filter((c) => c.value > 0).map((c) => c.asset_class));

  return (
    <Card>
      <CardHeader className="flex-row items-center justify-between space-y-0">
        <CardTitle>Target mix</CardTitle>
        {data.targets_set && (
          <Button
            variant="ghost"
            size="xs"
            disabled={clear.isPending}
            onClick={async () => {
              const ok = await confirm({
                title: "Clear targets?",
                description: "Drift and the rebalance plan go away until a new mix is saved.",
                confirmLabel: "Clear targets",
                destructive: true,
              });
              if (ok) clear.mutate();
            }}
          >
            Clear targets
          </Button>
        )}
      </CardHeader>
      <CardContent className="space-y-4">
        {!data.targets_set && (
          <p className="text-sm text-muted-foreground">
            Set a target percentage for each asset class. Targets must add up to 100%.
          </p>
        )}
        <Table density="compact" inset={false}>
          <TableHeader>
            <TableRow hover={false}>
              <TableHead>Asset class</TableHead>
              <TableHead className="text-right">Current</TableHead>
              <TableHead className="w-32 text-right">Target %</TableHead>
              <TableHead className="w-10"><span className="sr-only">Remove</span></TableHead>
            </TableRow>
          </TableHeader>
          <TableBody>
            {rows.map((row, i) => {
              const current = data.classes.find((c) => c.asset_class === row.asset_class);
              return (
                <TableRow key={row.asset_class} hover={false}>
                  <TableCell className="font-medium">{row.asset_class}</TableCell>
                  <TableCell className="text-right tabular-nums text-muted-foreground">
                    {current ? share(current.current_pct) : "—"}
                  </TableCell>
                  <TableCell className="text-right">
                    <Input
                      aria-label={`${row.asset_class} target percent`}
                      inputMode="decimal"
                      className="ml-auto h-8 w-24 text-right tabular-nums"
                      value={row.pct}
                      placeholder="0"
                      onChange={(e) => setPct(i, e.target.value)}
                    />
                  </TableCell>
                  <TableCell>
                    {!held.has(row.asset_class) && (
                      <Button
                        variant="ghost"
                        size="icon-sm"
                        aria-label={`Remove ${row.asset_class}`}
                        onClick={() => setRows((prev) => prev.filter((_, j) => j !== i))}
                      >
                        <X size={14} />
                      </Button>
                    )}
                  </TableCell>
                </TableRow>
              );
            })}
            <TableRow hover={false}>
              <TableCell className="font-medium">Total</TableCell>
              <TableCell />
              <TableCell className={cn("text-right font-medium tabular-nums", balanced ? "text-positive" : "text-warning")}>
                {share(total)}
              </TableCell>
              <TableCell />
            </TableRow>
          </TableBody>
        </Table>

        <div className="flex flex-wrap items-end gap-3">
          <Field label="Add a class" htmlFor="allocation-new-class" className="w-56">
            <Input
              id="allocation-new-class"
              value={newClass}
              placeholder="e.g. Fixed Income"
              onChange={(e) => setNewClass(e.target.value)}
              onKeyDown={(e) => { if (e.key === "Enter") { e.preventDefault(); addClass(); } }}
            />
          </Field>
          <Button variant="outline" size="md" onClick={addClass} disabled={!newClass.trim()}>
            <Plus size={14} />
            Add
          </Button>
          <Field label="Drift band (± pts)" htmlFor="allocation-band" className="w-36">
            <Input
              id="allocation-band"
              inputMode="decimal"
              className="tabular-nums"
              value={band}
              onChange={(e) => setBand(e.target.value)}
            />
          </Field>
          <div className="ml-auto flex items-center gap-3">
            {!balanced && (
              <span className="text-xs text-warning">Targets add up to {share(total)}, not 100%.</span>
            )}
            <Button onClick={() => save.mutate()} disabled={!balanced || save.isPending}>
              Save targets
            </Button>
          </div>
        </div>
        <FieldError>{error}</FieldError>
      </CardContent>
    </Card>
  );
}

// ── Drift ────────────────────────────────────────────────────────────────────

/**
 * Current share as a filled bar on a 0–max scale, with the target as a tick
 * and the band as a tinted span around it. Out-of-band classes fill in the
 * warning color.
 */
export function DriftBar({ row, band, max }: { row: AllocationClass; band: number; max: number }) {
  const scale = (pct: number) => `${Math.max(0, Math.min(100, (pct / max) * 100))}%`;
  const target = row.target_pct;
  return (
    <div
      className="relative h-2 w-full min-w-24 rounded-full bg-muted"
      role="img"
      aria-label={`${row.asset_class}: ${share(row.current_pct)} of ${share(target)} target`}
    >
      {target != null && (
        <div
          className="absolute inset-y-0 rounded-full bg-primary/15"
          style={{ left: scale(Math.max(0, target - band)), width: `calc(${scale(Math.min(max, target + band))} - ${scale(Math.max(0, target - band))})` }}
        />
      )}
      <div
        className={cn("absolute inset-y-0 left-0 rounded-full", row.out_of_band ? "bg-warning" : "bg-primary")}
        style={{ width: scale(row.current_pct) }}
      />
      {target != null && (
        <div className="absolute -inset-y-0.5 w-0.5 rounded-full bg-foreground" style={{ left: scale(target) }} />
      )}
    </div>
  );
}

function DriftCard({ data }: { data: AllocationData }) {
  const max = useMemo(
    () => Math.max(10, ...data.classes.map((c) => Math.max(c.current_pct, (c.target_pct ?? 0) + data.drift_band_pct))),
    [data],
  );

  if (data.classes.length === 0) {
    return (
      <Card>
        <EmptyState icon={Scale} title="No holdings yet." description="Drift appears once the portfolio has positions." />
      </Card>
    );
  }

  const columns: Column<AllocationClass>[] = [
    { key: "class", header: "Asset class", cellClassName: "font-medium", cell: (r) => r.asset_class },
    { key: "bar", header: "Current vs target", className: "w-1/3", hideBelow: "md", cell: (r) => <DriftBar row={r} band={data.drift_band_pct} max={max} /> },
    { key: "value", header: "Value", numeric: true, cell: (r) => formatCurrency(r.value) },
    { key: "current", header: "Current", numeric: true, cell: (r) => share(r.current_pct) },
    { key: "target", header: "Target", numeric: true, cellClassName: "text-muted-foreground", cell: (r) => share(r.target_pct) },
    { key: "drift", header: "Drift", numeric: true, cellClassName: (r) => (r.out_of_band ? "text-warning font-medium" : undefined), cell: (r) => points(r.drift_pct) },
    { key: "drift_value", header: "Drift $", numeric: true, hideBelow: "sm", cell: (r) => (r.drift_value == null ? "—" : formatCurrency(r.drift_value)) },
    {
      key: "status",
      header: "Status",
      align: "right",
      cell: (r) =>
        r.target_pct == null ? <span className="text-muted-foreground">—</span>
          : r.out_of_band ? <Badge className="bg-warning/15 text-warning">Outside band</Badge>
          : <Badge variant="success">In band</Badge>,
    },
  ];

  return (
    <Card>
      <CardHeader>
        <CardTitle>Drift</CardTitle>
      </CardHeader>
      <CardContent className="p-0">
        <DataTable caption="Drift by asset class" columns={columns} rows={data.classes} rowKey={(r) => r.asset_class} />
      </CardContent>
    </Card>
  );
}

// ── Rebalance plan ───────────────────────────────────────────────────────────

const TERM_LABEL: Record<RebalanceLot["term"], string> = { short: "Short-term", long: "Long-term", unknown: "Unknown term" };

function LotList({ trade }: { trade: RebalanceTrade }) {
  if (trade.lots.length === 0) {
    return <p className="px-4 py-3 text-xs text-muted-foreground">{trade.reason}</p>;
  }
  return (
    <div className="space-y-2 px-4 py-3">
      <p className="text-xs text-muted-foreground">{trade.reason}</p>
      <Table density="compact" inset={false}>
        <TableHeader>
          <TableRow hover={false}>
            <TableHead>Acquired</TableHead>
            <TableHead>Term</TableHead>
            <TableHead className="text-right">Shares</TableHead>
            <TableHead className="text-right">Proceeds</TableHead>
            <TableHead className="text-right">Cost basis</TableHead>
            <TableHead className="text-right">Est. gain</TableHead>
          </TableRow>
        </TableHeader>
        <TableBody>
          {trade.lots.map((lot, i) => (
            <TableRow key={i} hover={false}>
              <TableCell>{lot.acquired_date ? formatDate(lot.acquired_date) : "—"}</TableCell>
              <TableCell>{TERM_LABEL[lot.term]}</TableCell>
              <TableCell className="text-right tabular-nums">{lot.quantity.toLocaleString()}</TableCell>
              <TableCell className="text-right tabular-nums">{formatCurrency(lot.proceeds)}</TableCell>
              <TableCell className="text-right tabular-nums">{formatCurrency(lot.cost_basis)}</TableCell>
              <TableCell className={cn("text-right tabular-nums", lot.gain != null && moneyColor(lot.gain))}>
                {formatCurrency(lot.gain)}
              </TableCell>
            </TableRow>
          ))}
        </TableBody>
      </Table>
    </div>
  );
}

function WashSaleNote({ trade }: { trade: RebalanceTrade }) {
  const wash = trade.wash_sale;
  if (!wash) return null;
  const text = wash.source === "planned_buy"
    ? "This plan also buys it: the loss would be a wash sale."
    : `Bought ${wash.purchase_date ? formatDate(wash.purchase_date) : "recently"}${wash.purchase_account ? ` in ${wash.purchase_account}` : ""}: the loss may be a wash sale${wash.permanent ? ", lost for good in a retirement account" : ""}.`;
  return (
    <p className="mt-1 flex items-start gap-1 text-xs text-warning">
      <AlertTriangle size={12} className="mt-0.5 shrink-0" />
      {text}
    </p>
  );
}

function gainOf(t: RebalanceTrade) {
  return t.short_term_gain + t.long_term_gain;
}

export function PlanView({ plan }: { plan: RebalancePlan }) {
  if (plan.status === "within_band") {
    return (
      <EmptyState
        icon={Scale}
        title="Every class is inside its band."
        description="Nothing to rebalance. Enter new cash to invest to see where it should go."
      />
    );
  }
  if (plan.status !== "rebalance") {
    return <EmptyState icon={Scale} title="Nothing to rebalance yet." />;
  }

  const columns: Column<RebalanceTrade>[] = [
    {
      key: "action",
      header: "Action",
      cell: (t) => (t.action === "sell"
        ? <Badge variant="destructive">Sell</Badge>
        : <Badge variant="success">Buy</Badge>),
    },
    {
      key: "what",
      header: "Holding",
      cell: (t) => (
        <div>
          <p className="font-medium">{t.security_label ?? `Any ${t.asset_class}`}</p>
          <p className="text-xs text-muted-foreground">{t.asset_class}</p>
          <WashSaleNote trade={t} />
        </div>
      ),
    },
    {
      key: "account",
      header: "Account",
      hideBelow: "sm",
      cell: (t) => (
        <div className="flex flex-wrap items-center gap-1.5">
          <span>{t.account_name ?? "New cash"}</span>
          {t.tax_advantaged && <Badge variant="outline">Tax-advantaged</Badge>}
        </div>
      ),
    },
    { key: "amount", header: "Amount", numeric: true, cellClassName: "font-medium", cell: (t) => formatCurrency(t.amount) },
    {
      key: "gain",
      header: "Est. gain",
      numeric: true,
      cellClassName: (t) => (t.action === "sell" ? moneyColor(gainOf(t)) : "text-muted-foreground"),
      cell: (t) => {
        if (t.action === "buy") return "—";
        if (t.tax_advantaged) return "None realized";
        return (
          <div>
            <p>{formatCurrency(gainOf(t))}</p>
            <p className="text-xs text-muted-foreground">
              ST {formatCurrency(t.short_term_gain)} · LT {formatCurrency(t.long_term_gain)}
              {t.basis_unknown && " · basis unknown"}
            </p>
          </div>
        );
      },
    },
  ];

  return (
    <div className="space-y-3">
      <StatRibbon stats={[
        { label: "Sells", value: formatCurrency(plan.totals.sells) },
        { label: "Buys", value: formatCurrency(plan.totals.buys) },
        { label: "Est. short-term gain", value: formatCurrency(plan.totals.short_term_gain), highlight: plan.totals.short_term_gain > 0 ? "negative" : undefined },
        { label: "Est. long-term gain", value: formatCurrency(plan.totals.long_term_gain) },
        { label: "Est. total gain", value: formatCurrency(plan.totals.total_gain), dividerBefore: true },
      ]} />
      {plan.warnings.map((w) => (
        <p key={w} className="flex items-start gap-1.5 px-4 text-xs text-warning">
          <AlertTriangle size={12} className="mt-0.5 shrink-0" />
          {w}
        </p>
      ))}
      <DataTable
        caption="Suggested trades"
        columns={columns}
        rows={plan.trades}
        rowKey={(t, i) => `${t.action}:${t.account_id ?? "cash"}:${t.security_id ?? t.asset_class}:${i}`}
        detail={(t) => <LotList trade={t} />}
      />
      <div className="flex flex-wrap gap-x-4 gap-y-1 px-4 pb-4 text-xs text-muted-foreground">
        {plan.classes.map((c) => (
          <span key={c.asset_class}>
            {c.asset_class}: {share(c.after_pct)} after (target {share(c.target_pct)})
          </span>
        ))}
      </div>
    </div>
  );
}

function PlanCard() {
  const [cashInput, setCashInput] = useState("");
  const [newCash, setNewCash] = useState(0);
  const { data, isLoading, isError, refetch, isFetching } = useQuery(queries.rebalancePlan(newCash));

  const parsed = Number(cashInput.replace(/[$,\s]/g, "") || "0");
  const valid = Number.isFinite(parsed) && parsed >= 0;

  return (
    <Card>
      <CardHeader className="gap-3 sm:flex-row sm:items-end sm:justify-between sm:space-y-0">
        <div>
          <CardTitle>Rebalance plan</CardTitle>
          <p className="mt-1 max-w-xl text-xs text-muted-foreground">
            Sells come from tax-advantaged accounts first, then taxable lots at a loss, then the smallest
            long-term gains; short-term gains last. Gains are estimates from your lots.
          </p>
        </div>
        <form
          className="flex items-end gap-2"
          onSubmit={(e) => { e.preventDefault(); if (valid) setNewCash(Math.round(parsed * 100) / 100); }}
        >
          <Field label="New cash to invest" htmlFor="allocation-new-cash" className="w-40">
            <Input
              id="allocation-new-cash"
              inputMode="decimal"
              placeholder="$0"
              className="tabular-nums"
              value={cashInput}
              onChange={(e) => setCashInput(e.target.value)}
            />
          </Field>
          <Button type="submit" variant="outline" disabled={!valid || isFetching}>Update plan</Button>
        </form>
      </CardHeader>
      <CardContent className={cn("p-0", isFetching && !isLoading && "opacity-60 transition-opacity")}>
        {isLoading ? (
          <div className="space-y-2 p-6"><Skeleton className="h-8" /><Skeleton className="h-24" /></div>
        ) : isError || !data ? (
          <ErrorState title="Failed to build the rebalance plan" onRetry={() => refetch()} />
        ) : (
          <PlanView plan={data} />
        )}
        {data && data.new_cash > 0 && (
          <p className="px-4 pb-4 text-xs text-muted-foreground">
            Includes {formatCurrency(data.new_cash)} of new cash: targets are measured against {formatCurrency(data.post_total)}.
          </p>
        )}
      </CardContent>
    </Card>
  );
}
