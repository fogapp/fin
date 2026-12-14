import { useMutation, useQueryClient } from "@tanstack/react-query";
import { Check, Pencil, Trash2 } from "lucide-react";
import { api } from "@/api/client";
import { Badge } from "@/components/ui/badge";
import { Button } from "@/components/ui/button";
import { useConfirm } from "@/components/ui/confirm";
import { toast } from "@/components/ui/toast";
import { cn, formatCurrency, formatDate } from "@/lib/utils";
import type { EquityCompany, EquityGrant } from "@/api/types";
import { invalidate, keys } from "@/api/keys";
import { TYPE_LABEL, isOption } from "./grantColumns";
import { Table, TableBody, TableCell, TableRow } from "@/fog-ui/fog/table";

const EVENT_LABEL: Record<string, string> = {
  exercise: "Exercised",
  settlement: "Settled",
  sale: "Sold",
  cancellation: "Cancelled",
};

/** What a grant row opens onto: its vesting schedule, its events, and the grant's actions. */
export function GrantDetail({ grant: g, company, onEdit, onRecordEvent, onPlanExercise }: {
  grant: EquityGrant;
  company: EquityCompany;
  onEdit: () => void;
  onRecordEvent: () => void;
  /** Options only — opens the tax-aware exercise planner. */
  onPlanExercise?: () => void;
}) {
  const qc = useQueryClient();
  const confirm = useConfirm();

  const destroy = useMutation({
    mutationFn: () => api.delete(`/equity/grants/${g.id}`),
    onSuccess: () => {
      invalidate(qc, keys.equity);
      toast.success("Grant deleted");
    },
  });

  const deleteEvent = useMutation({
    mutationFn: (id: string) => api.delete(`/equity/events/${id}`),
    onSuccess: () => invalidate(qc, keys.equity),
  });

  async function handleDelete() {
    const ok = await confirm({
      title: `Delete grant ${g.label ?? TYPE_LABEL[g.grant_type]}?`,
      description: "Its vesting schedule and recorded events will be removed.",
      confirmLabel: "Delete",
      destructive: true,
    });
    if (ok) destroy.mutate();
  }

  return (
    <div className="grid gap-4 md:grid-cols-2">
      {/* Vesting schedule */}
      <div>
        <div className="mb-1.5 flex items-center justify-between">
          <p className="text-xs font-medium text-muted-foreground">Vesting schedule</p>
          {g.next_vest && (
            <p className="text-xs text-muted-foreground">
              Next: <span className="font-medium text-foreground">{g.next_vest.quantity.toLocaleString()}</span> on {formatDate(g.next_vest.date)}
            </p>
          )}
        </div>
        <div className="max-h-48 overflow-y-auto rounded-lg border bg-card">
          {g.tranches.length === 0 ? (
            <p className="px-3 py-2 text-xs text-muted-foreground">No schedule.</p>
          ) : (
            <Table density="compact" scroll={false} aria-label="Vesting schedule">
              <TableBody>
                {g.tranches.map((t, i) => (
                  <TableRow key={i} hover={false} className={cn(t.vested && "text-muted-foreground")}>
                    <TableCell className="w-6">
                      <Check size={11} className={cn("text-positive", t.vested ? "opacity-100" : "opacity-0")} />
                    </TableCell>
                    <TableCell className="pl-0">{formatDate(t.date)}</TableCell>
                    <TableCell className="text-right tabular-nums">{t.quantity.toLocaleString()}</TableCell>
                  </TableRow>
                ))}
              </TableBody>
            </Table>
          )}
        </div>
      </div>

      {/* Events + actions */}
      <div>
        <div className="mb-1.5 flex items-center justify-between">
          <p className="text-xs font-medium text-muted-foreground">Events</p>
          <div className="flex items-center gap-1">
            {isOption(g) && onPlanExercise && (
              <Button variant="outline" size="xs" onClick={onPlanExercise}>Plan exercise</Button>
            )}
            <Button variant="ghost" size="xs" onClick={onRecordEvent}>Record event</Button>
            <Button variant="ghost" size="icon-sm" aria-label="Edit grant" onClick={onEdit}>
              <Pencil size={13} />
            </Button>
            <Button
              variant="ghost"
              size="icon-sm"
              aria-label="Delete grant"
              onClick={handleDelete}
              className="text-destructive hover:bg-destructive/10 hover:text-destructive"
            >
              <Trash2 size={13} />
            </Button>
          </div>
        </div>
        {g.events.length === 0 ? (
          <p className="rounded-lg border bg-card px-3 py-2 text-xs text-muted-foreground">
            No events yet — exercises, settlements, and sales appear here.
          </p>
        ) : (
          <div className="max-h-48 divide-y overflow-y-auto rounded-lg border bg-card text-xs">
            {g.events.map((e) => (
              <div key={e.id} className="group flex items-center gap-2 px-3 py-1.5">
                <span className="font-medium">{EVENT_LABEL[e.kind]}</span>
                <span className="tabular-nums">{e.quantity.toLocaleString()}</span>
                {e.share_price != null && (
                  <span className="tabular-nums text-muted-foreground">@ {formatCurrency(e.share_price)}</span>
                )}
                {e.election_83b && <Badge variant="outline">83(b)</Badge>}
                <span className="ml-auto text-muted-foreground">{formatDate(e.occurred_on)}</span>
                <Button
                  variant="ghost"
                  size="icon-sm"
                  aria-label="Delete event"
                  onClick={() => deleteEvent.mutate(e.id)}
                  className="opacity-0 transition-opacity hover:bg-destructive/10 hover:text-destructive focus-visible:opacity-100 group-hover:opacity-100"
                >
                  <Trash2 size={11} />
                </Button>
              </div>
            ))}
          </div>
        )}
        {(g.exercised_quantity > 0 || g.settled_quantity > 0 || g.sold_quantity > 0) && (
          <p className="mt-1.5 text-xs text-muted-foreground">
            {g.exercised_quantity > 0 && <>Exercised {g.exercised_quantity.toLocaleString()} · </>}
            {g.settled_quantity > 0 && <>Settled {g.settled_quantity.toLocaleString()} · </>}
            {g.sold_quantity > 0 && <>Sold {g.sold_quantity.toLocaleString()} · </>}
            {company.name}
          </p>
        )}
      </div>
    </div>
  );
}
