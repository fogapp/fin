import { useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { Plus, X } from "lucide-react";
import { api } from "@/api/client";
import { queries } from "@/api/queries";
import { invalidate, keys } from "@/api/keys";
import { AccountCombobox } from "@/components/AccountCombobox";
import { Button } from "@/components/ui/button";
import { Field } from "@/components/ui/field";
import { FormDialog } from "@/components/ui/form-dialog";
import { Input } from "@/components/ui/input";
import { Select } from "@/components/ui/select";
import { toast } from "@/components/ui/toast";
import type { SavingsGoal, SavingsGoalAllocation, SavingsGoalPayload } from "@/api/types";

// Create or edit a savings goal. A goal is funded by one or more accounts,
// each counted in full, up to a fixed amount ("$10k of the HYSA"), or as a
// share of its balance — so one account can fund several goals.

interface LinkRow {
  account_id: string;
  allocation: SavingsGoalAllocation;
  amount: string;
}

const ALLOCATION_LABELS: Record<SavingsGoalAllocation, string> = {
  full: "Whole balance",
  fixed: "Fixed amount",
  share: "Share of balance",
};

export function GoalDialog({ goal, onClose }: { goal?: SavingsGoal; onClose: () => void }) {
  const qc = useQueryClient();
  const { data: accounts = [] } = useQuery(queries.accounts());
  const tracked = accounts.filter((a) => a.kind !== "external");

  const [name, setName] = useState(goal?.name ?? "");
  const [target, setTarget] = useState(goal ? String(goal.target_amount) : "");
  const [targetDate, setTargetDate] = useState(goal?.target_date ?? "");
  const [links, setLinks] = useState<LinkRow[]>(
    goal?.accounts.map((a) => ({
      account_id: a.account_id,
      allocation: a.allocation,
      amount: String(a.allocation === "fixed" ? a.fixed_amount ?? "" : a.allocation === "share" ? a.share_percent ?? "" : ""),
    })) ?? [{ account_id: "", allocation: "full", amount: "" }],
  );
  const [error, setError] = useState("");

  const updateLink = (i: number, patch: Partial<LinkRow>) =>
    setLinks((rows) => rows.map((r, j) => (j === i ? { ...r, ...patch } : r)));

  const save = useMutation({
    mutationFn: () => {
      const payload: SavingsGoalPayload = {
        name: name.trim(),
        target_amount: Number(target),
        target_date: targetDate || null,
        accounts: links.map((l) => ({
          account_id: l.account_id,
          allocation: l.allocation,
          fixed_amount: l.allocation === "fixed" ? Number(l.amount) : null,
          share_percent: l.allocation === "share" ? Number(l.amount) : null,
        })),
      };
      return goal
        ? api.patch<SavingsGoal>(`/planning/goals/${goal.id}`, payload)
        : api.post<SavingsGoal>("/planning/goals", payload);
    },
    onSuccess: () => {
      invalidate(qc, keys.savingsGoals);
      toast.success(goal ? "Goal saved" : "Goal created");
      onClose();
    },
    onError: (err: Error) => setError(err.message),
  });

  const linksValid = links.length > 0 && links.every((l) =>
    l.account_id !== "" &&
    (l.allocation === "full" || (Number(l.amount) > 0 && (l.allocation !== "share" || Number(l.amount) <= 100))));
  const canSave = !save.isPending && name.trim() !== "" && Number(target) > 0 && linksValid;

  return (
    <FormDialog
      title={goal ? `Edit ${goal.name}` : "New savings goal"}
      size="md"
      onClose={onClose}
      onSubmit={() => save.mutate()}
      canSubmit={canSave}
      isPending={save.isPending}
      error={error}
      submitLabel={goal ? "Save goal" : "Create goal"}
    >
      <Field label="Name" required htmlFor="goal-name">
        <Input id="goal-name" value={name} onChange={(e) => setName(e.target.value)} placeholder="e.g. Emergency fund" autoFocus />
      </Field>
      <div className="grid grid-cols-2 gap-3">
        <Field label="Target amount" required htmlFor="goal-target">
          <Input id="goal-target" type="number" min="0" step="any" className="tabular-nums"
            value={target} onChange={(e) => setTarget(e.target.value)} />
        </Field>
        <Field label="Target date" htmlFor="goal-date">
          <Input id="goal-date" type="date" value={targetDate} onChange={(e) => setTargetDate(e.target.value)} />
        </Field>
      </div>

      <fieldset className="space-y-2">
        <legend className="text-sm font-medium">Funded by</legend>
        {links.map((link, i) => (
          <div key={i} className="flex flex-wrap items-center gap-2">
            <AccountCombobox
              value={link.account_id}
              onChange={(id) => updateLink(i, { account_id: id })}
              accounts={tracked}
              excludeIds={links.filter((_, j) => j !== i).map((l) => l.account_id)}
              allowCreate={false}
              placeholder="Search accounts…"
              className="min-w-48 flex-1"
            />
            <Select
              aria-label={`How account ${i + 1} counts`}
              value={link.allocation}
              onChange={(e) => updateLink(i, { allocation: e.target.value as SavingsGoalAllocation, amount: "" })}
              className="w-40"
            >
              {(Object.keys(ALLOCATION_LABELS) as SavingsGoalAllocation[]).map((k) => (
                <option key={k} value={k}>{ALLOCATION_LABELS[k]}</option>
              ))}
            </Select>
            {link.allocation !== "full" && (
              <Input
                aria-label={link.allocation === "fixed" ? `Amount of account ${i + 1}` : `Percent of account ${i + 1}`}
                type="number" min="0" max={link.allocation === "share" ? 100 : undefined} step="any"
                placeholder={link.allocation === "fixed" ? "$" : "%"}
                value={link.amount} onChange={(e) => updateLink(i, { amount: e.target.value })}
                className="w-24 tabular-nums"
              />
            )}
            {links.length > 1 && (
              <Button type="button" variant="ghost" size="icon-sm" aria-label={`Remove account ${i + 1}`}
                onClick={() => setLinks((rows) => rows.filter((_, j) => j !== i))}>
                <X size={14} />
              </Button>
            )}
          </div>
        ))}
        <Button type="button" variant="ghost" size="sm"
          onClick={() => setLinks((rows) => [...rows, { account_id: "", allocation: "full", amount: "" }])}>
          <Plus size={14} />
          Add account
        </Button>
      </fieldset>
    </FormDialog>
  );
}
