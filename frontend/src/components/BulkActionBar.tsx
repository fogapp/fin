import { useState } from "react";
import { useQuery, useMutation, useQueryClient } from "@tanstack/react-query";
import { Combobox, type ComboboxOption } from "@/fog-ui/fog/combobox";
import { BulkBar } from "@/fog-ui/fog/table-toolbar";
import { toast } from "@/components/ui/toast";
import { queries } from "@/api/queries";
import { api } from "@/api/client";
import { invalidate, keys } from "@/api/keys";

// ── Bulk action bar ───────────────────────────────────────────────────────────
// Fin's bulk mutations, in fog-ui's bar for the ticked rows (the count and
// "Clear selection" are the bar's). Nothing renders while nothing is ticked.

type Kind = "merchant" | "category" | "tags";

const KINDS: { kind: Kind; label: string; plural: string }[] = [
  { kind: "merchant", label: "Assign merchant", plural: "merchants" },
  { kind: "category", label: "Assign category", plural: "categories" },
  { kind: "tags", label: "Assign tags", plural: "tags" },
];

export function BulkActionBar({ ids, onClear }: {
  ids: readonly string[];
  onClear: () => void;
}) {
  const qc = useQueryClient();
  // Each list loads once its picker is reached for, not with the bar.
  const [wanted, setWanted] = useState<ReadonlySet<Kind>>(new Set());
  const want = (k: Kind) => { if (!wanted.has(k)) setWanted(new Set(wanted).add(k)); };

  const { data: merchants = [] } = useQuery({ ...queries.merchants(), enabled: wanted.has("merchant") });
  const { data: categories = [] } = useQuery({ ...queries.categories(), enabled: wanted.has("category") });
  const { data: allTags = [] } = useQuery({ ...queries.tags(), enabled: wanted.has("tags") });

  // One bulk_update request for the whole selection instead of a request per
  // row — 250 rows used to mean 250 PATCHes, each with its own cache bump and
  // follow-up jobs. Bulk apply is the legitimate full-invalidation case: many
  // rows changed, so one refetch at the end is cheaper than patching each row
  // into the cache.
  const bulkUpdate = useMutation({
    mutationFn: (payload: { merchant_id?: string; category_id?: string; tag_ids?: string[] }) =>
      api.post("/cash_transactions/bulk_update", { ids, ...payload }),
    onSuccess: () => {
      invalidate(qc, keys.cashTransactions, keys.tags);
      onClear();
    },
    // The bulk endpoint is all-or-nothing; keep the selection so the action
    // can be retried.
    onError: () => toast.error(`Failed to update ${ids.length} rows`),
  });

  const options: Record<Kind, ComboboxOption[]> = {
    merchant: merchants.map((m) => ({ value: m.id, label: m.name })),
    category: categories.map((c) => ({ value: c.id, label: c.name })),
    tags: allTags.map((t) => ({ value: t.id, label: t.name })),
  };

  function assign(kind: Kind, id: string) {
    if (kind === "merchant") bulkUpdate.mutate({ merchant_id: id });
    else if (kind === "category") bulkUpdate.mutate({ category_id: id });
    else bulkUpdate.mutate({ tag_ids: [id] });
  }

  return (
    <BulkBar count={ids.length} onClear={onClear} className="bg-card px-3 py-1.5 text-xs">
      {KINDS.map(({ kind, label, plural }) => (
        <span key={kind} onPointerDownCapture={() => want(kind)} onFocusCapture={() => want(kind)} onClickCapture={() => want(kind)}>
          <Combobox
            trigger={
              <button aria-label={label} className="rounded px-2 py-0.5 text-muted-foreground transition-colors hover:bg-accent focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-primary disabled:opacity-50 aria-expanded:bg-accent aria-expanded:text-foreground">
                {bulkUpdate.isPending ? "Updating…" : label}
              </button>
            }
            searchPlaceholder={`Search ${plural}…`}
            emptyText="No results"
            options={options[kind]}
            value={null}
            onChange={(id) => { if (id) assign(kind, id); }}
            disabled={bulkUpdate.isPending}
            contentClassName="w-56 text-xs"
          />
        </span>
      ))}
    </BulkBar>
  );
}
