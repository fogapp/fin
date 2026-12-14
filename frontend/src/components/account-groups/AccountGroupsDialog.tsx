import { useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { ChevronDown, ChevronUp, Plus } from "lucide-react";
import { api } from "@/api/client";
import { queries } from "@/api/queries";
import { invalidate, keys } from "@/api/keys";
import type { AccountGroup, AccountWithStats } from "@/api/types";
import { Dialog, DialogContent, DialogHeader } from "@/components/ui/dialog";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Checkbox } from "@/components/ui/checkbox";
import { Field, FieldError } from "@/components/ui/field";
import { EmptyState } from "@/components/ui/empty-state";
import { useConfirm } from "@/components/ui/confirm";
import { toast } from "@/components/ui/toast";
import { cn } from "@/lib/utils";

// ── Account groups dialog ─────────────────────────────────────────────────────
// Create, rename, reorder and delete the household's account groups, and pick
// each group's accounts. The list on the left is the household's order (the
// order the pickers and Net Worth's breakdown use); the editor on the right
// saves one group at a time. Deleting a group never touches its accounts.

const NEW = "new";

/** Everything a group's membership feeds: the scoped views and the
 *  account list's group badges. */
function invalidateGroupViews(qc: ReturnType<typeof useQueryClient>) {
  return invalidate(qc, keys.accountGroups, keys.accounts, keys.netWorth, keys.portfolio, keys.sells, keys.dividends);
}

export function AccountGroupsDialog({ initialGroupId = null, onClose }: {
  /** The group to open on; the first group (or a new one) otherwise. */
  initialGroupId?: string | null;
  onClose: () => void;
}) {
  const qc = useQueryClient();
  const { data: groups = [], isLoading } = useQuery(queries.accountGroups());
  const { data: accounts = [] } = useQuery(queries.accounts());
  const [picked, setPicked] = useState<string | null>(initialGroupId);

  // An explicit pick wins; otherwise the first group, or a blank new one.
  const selected = picked === NEW || groups.some((g) => g.id === picked)
    ? picked
    : groups[0]?.id ?? (isLoading ? null : NEW);
  const group = groups.find((g) => g.id === selected) ?? null;

  const reorder = useMutation({
    mutationFn: (ids: string[]) => api.patch<AccountGroup[]>("/account_groups/reorder", { ids }),
    onSuccess: (ordered) => {
      qc.setQueryData(queries.accountGroups().queryKey, ordered);
      invalidateGroupViews(qc);
    },
  });

  function move(id: string, by: -1 | 1) {
    const ids = groups.map((g) => g.id);
    const from = ids.indexOf(id);
    const to = from + by;
    if (to < 0 || to >= ids.length) return;
    [ids[from], ids[to]] = [ids[to], ids[from]];
    reorder.mutate(ids);
  }

  return (
    <Dialog open onOpenChange={(open) => { if (!open) onClose(); }}>
      <DialogContent size="lg">
        <DialogHeader title="Account groups" />
        <div className="grid md:grid-cols-[13rem_1fr]">
          <nav aria-label="Account groups" className="flex flex-col border-b md:border-b-0 md:border-r">
            <ul className="max-h-48 overflow-y-auto py-1 md:max-h-[26rem]">
              {groups.map((g, i) => (
                <li key={g.id} className="group/row flex items-center">
                  <button
                    type="button"
                    onClick={() => setPicked(g.id)}
                    aria-current={g.id === selected ? "true" : undefined}
                    className={cn(
                      "flex min-w-0 flex-1 items-center justify-between gap-2 px-4 py-2 text-left text-sm transition-colors hover:bg-accent focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-inset focus-visible:ring-primary",
                      g.id === selected && "bg-primary/8 text-primary",
                    )}
                  >
                    <span className="truncate font-medium">{g.name}</span>
                    <span className="shrink-0 text-xs text-muted-foreground">{g.account_ids.length}</span>
                  </button>
                  <div className="flex shrink-0 pr-1">
                    <Button variant="ghost" size="icon-sm" aria-label={`Move ${g.name} up`}
                      disabled={i === 0 || reorder.isPending} onClick={() => move(g.id, -1)}>
                      <ChevronUp size={14} />
                    </Button>
                    <Button variant="ghost" size="icon-sm" aria-label={`Move ${g.name} down`}
                      disabled={i === groups.length - 1 || reorder.isPending} onClick={() => move(g.id, 1)}>
                      <ChevronDown size={14} />
                    </Button>
                  </div>
                </li>
              ))}
            </ul>
            <div className="border-t p-2">
              <Button variant="ghost" size="sm" className="w-full justify-start" onClick={() => setPicked(NEW)}>
                <Plus size={14} /> New group
              </Button>
            </div>
          </nav>

          {selected === null ? null : (
            <GroupEditor
              key={selected}
              group={group}
              accounts={accounts}
              onSaved={(id) => setPicked(id)}
              onDeleted={() => setPicked(null)}
              onCancel={onClose}
            />
          )}
        </div>
      </DialogContent>
    </Dialog>
  );
}

function GroupEditor({ group, accounts, onSaved, onDeleted, onCancel }: {
  /** null for a group not saved yet. */
  group: AccountGroup | null;
  accounts: AccountWithStats[];
  onSaved: (id: string) => void;
  onDeleted: () => void;
  onCancel: () => void;
}) {
  const qc = useQueryClient();
  const confirm = useConfirm();
  const [name, setName] = useState(group?.name ?? "");
  const [members, setMembers] = useState<Set<string>>(() => new Set(group?.account_ids ?? []));
  const [error, setError] = useState("");

  // External accounts are transfer counterparties with no balance; a roll-up
  // of them would always read zero.
  const choices = accounts.filter((a) => a.kind !== "external");

  const save = useMutation({
    mutationFn: () => {
      const body = { name: name.trim(), account_ids: [...members] };
      return group
        ? api.patch<AccountGroup>(`/account_groups/${group.id}`, body)
        : api.post<AccountGroup>("/account_groups", body);
    },
    onSuccess: (saved) => {
      invalidateGroupViews(qc);
      toast.success(`Saved “${saved.name}”`);
      onSaved(saved.id);
    },
    onError: (e: Error) => setError(e.message),
  });

  const remove = useMutation({
    mutationFn: (id: string) => api.delete(`/account_groups/${id}`),
    onSuccess: () => {
      invalidateGroupViews(qc);
      onDeleted();
    },
  });

  async function handleDelete() {
    if (!group) return;
    const ok = await confirm({
      title: `Delete “${group.name}”?`,
      description: "The group goes away; its accounts and their history stay as they are.",
      confirmLabel: "Delete group",
      destructive: true,
    });
    if (ok) remove.mutate(group.id);
  }

  function toggle(id: string, on: boolean) {
    setMembers((prev) => {
      const next = new Set(prev);
      if (on) next.add(id);
      else next.delete(id);
      return next;
    });
  }

  const canSave = name.trim().length > 0 && !save.isPending;

  return (
    <form
      className="flex min-w-0 flex-col"
      onSubmit={(e) => { e.preventDefault(); if (canSave) { setError(""); save.mutate(); } }}
    >
      <div className="space-y-4 p-5">
        <Field label="Name" htmlFor="account-group-name" required>
          <Input
            id="account-group-name"
            value={name}
            maxLength={60}
            autoFocus={!group}
            placeholder="e.g. Retirement"
            onChange={(e) => setName(e.target.value)}
          />
        </Field>

        <fieldset className="space-y-1">
          <legend className="text-xs font-medium text-muted-foreground">Accounts</legend>
          {choices.length === 0 ? (
            <EmptyState title="No accounts yet." className="py-6" />
          ) : (
            <ul className="max-h-64 divide-y overflow-y-auto rounded-lg border">
              {choices.map((a) => (
                <li key={a.id}>
                  <label className="flex cursor-pointer items-center gap-3 px-3 py-2 text-sm hover:bg-accent">
                    <Checkbox checked={members.has(a.id)} onChange={(e) => toggle(a.id, e.target.checked)} />
                    <span className="min-w-0 flex-1 truncate">{a.name}</span>
                    <span className="shrink-0 text-xs text-muted-foreground">
                      {[a.broker_name, a.hidden ? "hidden" : null].filter(Boolean).join(" · ")}
                    </span>
                  </label>
                </li>
              ))}
            </ul>
          )}
          <p className="text-xs text-muted-foreground">
            An account can sit in several groups; each group counts it once.
          </p>
        </fieldset>
        <FieldError>{error}</FieldError>
      </div>

      <div className="mt-auto flex items-center gap-2 border-t px-5 py-4">
        {group && (
          <Button type="button" variant="ghost" size="sm" className="text-destructive hover:text-destructive"
            disabled={remove.isPending} onClick={handleDelete}>
            Delete group
          </Button>
        )}
        <div className="ml-auto flex items-center gap-2">
          <Button type="button" variant="outline" size="sm" onClick={onCancel}>Close</Button>
          <Button type="submit" size="sm" disabled={!canSave}>
            {save.isPending ? "Saving…" : group ? "Save group" : "Create group"}
          </Button>
        </div>
      </div>
    </form>
  );
}
