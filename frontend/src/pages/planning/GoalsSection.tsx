import { useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { Pencil, Plus, Target, Trash2 } from "lucide-react";
import { api } from "@/api/client";
import { queries } from "@/api/queries";
import { invalidate, keys } from "@/api/keys";
import { PageHeader } from "@/components/layout/PageHeader";
import { ErrorState } from "@/components/PageState";
import { StatRibbon } from "@/components/StatRibbon";
import { Badge } from "@/components/ui/badge";
import { Button } from "@/components/ui/button";
import { Card, CardContent } from "@/components/ui/card";
import { useConfirm } from "@/components/ui/confirm";
import { EmptyState } from "@/components/ui/empty-state";
import { Skeleton } from "@/components/ui/skeleton";
import { toast } from "@/components/ui/toast";
import { MeterBar } from "@/pages/dashboard/shell";
import { monthLabel } from "@/lib/monthLabel";
import { formatCurrency, formatDate } from "@/lib/utils";
import type { SavingsGoal, SavingsGoalAccount, SavingsGoalStatus } from "@/api/types";
import { GoalDialog } from "./GoalDialog";

// ── Savings goals ─────────────────────────────────────────────────────────────
// Named targets funded by real accounts. Progress is what the linked accounts
// hold today; the monthly rate is confirmed transfers in (interest and market
// growth raise the balance but aren't contributions, so projections lean
// conservative).

const STATUS: Record<SavingsGoalStatus, { label: string; variant: "default" | "success" | "destructive" | "outline" }> = {
  reached:        { label: "Reached",   variant: "success" },
  on_track:       { label: "On track",  variant: "success" },
  behind:         { label: "Behind",    variant: "destructive" },
  no_target_date: { label: "No date",   variant: "outline" },
};

export function GoalsSection() {
  const { data: goals, isLoading, isError, refetch } = useQuery(queries.savingsGoals());
  const [dialog, setDialog] = useState<{ goal?: SavingsGoal } | null>(null);

  if (isLoading) return <GoalsLoading />;
  if (isError || !goals) return <ErrorState title="Failed to load savings goals" onRetry={() => refetch()} />;

  const saved = goals.reduce((s, g) => s + g.current_amount, 0);
  const targets = goals.reduce((s, g) => s + g.target_amount, 0);
  const monthly = goals.reduce((s, g) => s + g.monthly_contribution_rate, 0);

  return (
    <div className="flex flex-col">
      <PageHeader
        title="Savings Goals"
        subtitle={goals.length > 0 ? `${goals.length} goal${goals.length === 1 ? "" : "s"}` : undefined}
      >
        {goals.length > 0 && (
          <Button size="sm" onClick={() => setDialog({})}>
            <Plus size={14} />
            New goal
          </Button>
        )}
      </PageHeader>

      {goals.length > 0 && (
        <StatRibbon borderTop={false} stats={[
          { label: "Saved", value: formatCurrency(saved, true) },
          { label: "Targets", value: formatCurrency(targets, true) },
          { label: "Going in", value: `${formatCurrency(monthly, true)}/mo` },
        ]} />
      )}

      <div className="space-y-4 p-6">
        {goals.length === 0 ? (
          <EmptyState
            icon={Target}
            title="No savings goals yet."
            description="Name a target — an emergency fund, a trip, a down payment — and link the accounts that fund it. Fin tracks progress from their balances and the transfers you confirm."
            action={
              <Button size="sm" onClick={() => setDialog({})}>
                <Plus size={14} />
                New goal
              </Button>
            }
          />
        ) : (
          <div className="grid gap-4 lg:grid-cols-2">
            {goals.map((goal) => (
              <GoalCard key={goal.id} goal={goal} onEdit={() => setDialog({ goal })} />
            ))}
          </div>
        )}
      </div>

      {dialog && <GoalDialog goal={dialog.goal} onClose={() => setDialog(null)} />}
    </div>
  );
}

function GoalCard({ goal, onEdit }: { goal: SavingsGoal; onEdit: () => void }) {
  const qc = useQueryClient();
  const confirm = useConfirm();
  const status = STATUS[goal.status];

  const remove = useMutation({
    mutationFn: () => api.delete(`/planning/goals/${goal.id}`),
    onSuccess: () => {
      invalidate(qc, keys.savingsGoals);
      toast.success("Goal deleted");
    },
  });

  async function onDelete() {
    if (await confirm({
      title: `Delete "${goal.name}"?`,
      description: "The goal goes away; the accounts and their transfers are untouched.",
      confirmLabel: "Delete",
      destructive: true,
    })) remove.mutate();
  }

  const tone = goal.status === "behind" ? "warning" : "primary";

  return (
    <Card>
      <CardContent className="space-y-3 p-4">
        <div className="flex items-start justify-between gap-2">
          <div className="min-w-0">
            <p className="truncate font-medium">{goal.name}</p>
            <p className="text-xs text-muted-foreground">
              {goal.target_date ? `By ${formatDate(goal.target_date)}` : "No target date"}
            </p>
          </div>
          <div className="flex shrink-0 items-center gap-1">
            <Badge variant={status.variant}>{status.label}</Badge>
            <Button variant="ghost" size="icon-sm" aria-label={`Edit ${goal.name}`} onClick={onEdit}>
              <Pencil size={14} />
            </Button>
            <Button variant="ghost" size="icon-sm" aria-label={`Delete ${goal.name}`} onClick={onDelete} disabled={remove.isPending}>
              <Trash2 size={14} />
            </Button>
          </div>
        </div>

        <div className="space-y-1.5">
          <div className="flex items-baseline justify-between">
            <span className="text-lg font-semibold tabular-nums">{formatCurrency(goal.current_amount)}</span>
            <span className="text-xs text-muted-foreground">of {formatCurrency(goal.target_amount)}</span>
          </div>
          <div role="progressbar" aria-label={`${goal.name} progress`} aria-valuemin={0} aria-valuemax={100}
            aria-valuenow={Math.min(100, Math.round(goal.percent))}>
            <MeterBar value={goal.current_amount} max={goal.target_amount} tone={tone} />
          </div>
          <p className="text-xs text-muted-foreground">
            {Math.round(goal.percent)}%
            {goal.remaining_amount > 0 && <> · {formatCurrency(goal.remaining_amount)} to go</>}
          </p>
        </div>

        <GoalOutlook goal={goal} />

        <ul className="space-y-0.5 border-t pt-2 text-xs text-muted-foreground">
          {goal.accounts.map((a) => (
            <li key={a.id} className="flex items-baseline justify-between gap-2">
              <span className="truncate">{a.account_name} <span className="text-muted-foreground/70">· {allocationLabel(a)}</span></span>
              <span className="tabular-nums">{formatCurrency(a.counted)}</span>
            </li>
          ))}
        </ul>
      </CardContent>
    </Card>
  );
}

/** Rate, projection and (with a date) what it takes — one or two quiet lines. */
function GoalOutlook({ goal }: { goal: SavingsGoal }) {
  if (goal.status === "reached") {
    return <p className="text-sm text-positive">Target reached{goal.reached_at ? ` ${formatDate(goal.reached_at.slice(0, 10))}` : ""}.</p>;
  }

  const rate = goal.monthly_contribution_rate;
  return (
    <div className="space-y-0.5 text-sm">
      <p>
        <span className="tabular-nums">{formatCurrency(rate)}</span>
        <span className="text-muted-foreground">/mo going in over the last 6 months</span>
        {goal.projected_completion
          ? <span className="text-muted-foreground"> · done by {monthLabel(goal.projected_completion)}</span>
          : <span className="text-muted-foreground"> · no finish date at this rate</span>}
      </p>
      {goal.required_monthly != null && (
        <p className={goal.status === "behind" ? "text-negative" : "text-muted-foreground"}>
          Needs <span className="tabular-nums">{formatCurrency(goal.required_monthly)}</span>/mo to hit the date
        </p>
      )}
    </div>
  );
}

function allocationLabel(a: SavingsGoalAccount): string {
  if (a.allocation === "fixed") return `up to ${formatCurrency(a.fixed_amount, true)}`;
  if (a.allocation === "share") return `${a.share_percent}% of ${formatCurrency(a.balance, true)}`;
  return "whole balance";
}

function GoalsLoading() {
  return (
    <div className="space-y-6 p-6">
      <Skeleton className="h-6 w-32" />
      <div className="grid gap-4 lg:grid-cols-2">
        <Skeleton className="h-48 rounded-xl" />
        <Skeleton className="h-48 rounded-xl" />
      </div>
    </div>
  );
}
