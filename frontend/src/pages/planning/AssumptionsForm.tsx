import { useState } from "react";
import { useMutation, useQueryClient } from "@tanstack/react-query";
import { Plus, X } from "lucide-react";
import { api } from "@/api/client";
import { keys } from "@/api/keys";
import { Button } from "@/components/ui/button";
import { Checkbox } from "@/components/ui/checkbox";
import { Field, FieldError } from "@/components/ui/field";
import { Input } from "@/components/ui/input";
import { toast } from "@/components/ui/toast";
import { formatCurrency } from "@/lib/utils";
import type { RetirementPlanPayload, RetirementProjection } from "@/api/types";

// The household's FIRE assumptions. Spending and contribution left blank
// follow the last twelve months of cashflow (the placeholder shows what that
// is today), so a household that never edits them keeps tracking reality.
// Saving answers with the re-run projection, which replaces the cached one.

interface MemberRow {
  name: string;
  birth_year: string;
}

export function AssumptionsForm({ data }: { data: RetirementProjection }) {
  const qc = useQueryClient();
  const a = data.assumptions;
  const [form, setForm] = useState({
    annual_spending: a.annual_spending?.toString() ?? "",
    annual_contribution: a.annual_contribution?.toString() ?? "",
    withdrawal_rate: String(a.withdrawal_rate),
    expected_real_return: String(a.expected_real_return),
    return_volatility: String(a.return_volatility),
    target_retirement_age: String(a.target_retirement_age),
    include_home_equity: a.include_home_equity,
  });
  const [members, setMembers] = useState<MemberRow[]>(
    a.members.map((m) => ({ name: m.name, birth_year: String(m.birth_year) })),
  );
  const [error, setError] = useState("");

  const set = <K extends keyof typeof form>(key: K) => (value: typeof form[K]) =>
    setForm((f) => ({ ...f, [key]: value }));
  const blankToNull = (v: string) => (v.trim() === "" ? null : Number(v));

  const save = useMutation({
    mutationFn: () => {
      const payload: RetirementPlanPayload = {
        annual_spending: blankToNull(form.annual_spending),
        annual_contribution: blankToNull(form.annual_contribution),
        withdrawal_rate: Number(form.withdrawal_rate),
        expected_real_return: Number(form.expected_real_return),
        return_volatility: Number(form.return_volatility),
        target_retirement_age: Number(form.target_retirement_age),
        include_home_equity: form.include_home_equity,
        members: members
          .filter((m) => m.birth_year.trim() !== "")
          .map((m) => ({ name: m.name.trim(), birth_year: Number(m.birth_year) })),
      };
      return api.put<RetirementProjection>("/planning/retirement", payload);
    },
    onSuccess: (projection) => {
      setError("");
      qc.setQueryData(keys.retirement, projection);
      toast.success("Plan saved");
    },
    onError: (err: Error) => setError(err.message),
  });

  const thisYear = new Date().getFullYear();

  return (
    <form
      className="space-y-4"
      onSubmit={(e) => { e.preventDefault(); if (!save.isPending) save.mutate(); }}
    >
      <div className="grid grid-cols-2 gap-3">
        <Field label="Spending / year" htmlFor="fire-spend" className="col-span-2">
          <Input
            id="fire-spend" type="number" min="0" step="1000" className="tabular-nums"
            value={form.annual_spending} onChange={(e) => set("annual_spending")(e.target.value)}
            placeholder={`${formatCurrency(data.defaults.annual_spending)} (last 12 months)`}
          />
        </Field>
        <Field label="Saving / year" htmlFor="fire-save" className="col-span-2">
          <Input
            id="fire-save" type="number" step="1000" className="tabular-nums"
            value={form.annual_contribution} onChange={(e) => set("annual_contribution")(e.target.value)}
            placeholder={`${formatCurrency(data.defaults.annual_contribution)} (last 12 months)`}
          />
        </Field>
        <Field label="Withdrawal rate %" htmlFor="fire-swr">
          <Input id="fire-swr" type="number" min="0.5" max="20" step="0.25" className="tabular-nums"
            value={form.withdrawal_rate} onChange={(e) => set("withdrawal_rate")(e.target.value)} />
        </Field>
        <Field label="Retire at age" htmlFor="fire-age">
          <Input id="fire-age" type="number" min="18" max="100" step="1" className="tabular-nums"
            value={form.target_retirement_age} onChange={(e) => set("target_retirement_age")(e.target.value)} />
        </Field>
        <Field label="Real return %" htmlFor="fire-return">
          <Input id="fire-return" type="number" min="-10" max="20" step="0.25" className="tabular-nums"
            value={form.expected_real_return} onChange={(e) => set("expected_real_return")(e.target.value)} />
        </Field>
        <Field label="Volatility %" htmlFor="fire-vol">
          <Input id="fire-vol" type="number" min="0" max="60" step="0.5" className="tabular-nums"
            value={form.return_volatility} onChange={(e) => set("return_volatility")(e.target.value)} />
        </Field>
      </div>

      <label className="flex cursor-pointer select-none items-center gap-2 text-sm">
        <Checkbox
          checked={form.include_home_equity}
          onChange={(e) => set("include_home_equity")(e.target.checked)}
        />
        Count home equity
      </label>

      <fieldset className="space-y-2">
        <legend className="text-sm font-medium">People</legend>
        <p className="text-xs text-muted-foreground">
          The retirement age is measured against the first person listed.
        </p>
        {members.map((m, i) => (
          <div key={i} className="flex items-center gap-2">
            <Input
              aria-label={`Person ${i + 1} name`} placeholder="Name" value={m.name} className="flex-1"
              onChange={(e) => setMembers((rows) => rows.map((r, j) => (j === i ? { ...r, name: e.target.value } : r)))}
            />
            <Input
              aria-label={`Person ${i + 1} birth year`} placeholder="Born" type="number" min="1900" max={thisYear}
              value={m.birth_year} className="w-24 tabular-nums"
              onChange={(e) => setMembers((rows) => rows.map((r, j) => (j === i ? { ...r, birth_year: e.target.value } : r)))}
            />
            <Button
              type="button" variant="ghost" size="icon-sm" aria-label={`Remove person ${i + 1}`}
              onClick={() => setMembers((rows) => rows.filter((_, j) => j !== i))}
            >
              <X size={14} />
            </Button>
          </div>
        ))}
        {members.length < 6 && (
          <Button type="button" variant="ghost" size="sm" onClick={() => setMembers((rows) => [...rows, { name: "", birth_year: "" }])}>
            <Plus size={14} />
            Add person
          </Button>
        )}
      </fieldset>

      <FieldError>{error}</FieldError>

      <div className="flex justify-end">
        <Button type="submit" size="sm" disabled={save.isPending}>
          {save.isPending ? "Saving…" : "Save plan"}
        </Button>
      </div>
    </form>
  );
}
