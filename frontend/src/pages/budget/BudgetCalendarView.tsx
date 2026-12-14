import { useState } from "react";
import { keepPreviousData, useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { ChevronLeft, ChevronRight } from "lucide-react";
import { queries } from "@/api/queries";
import { mutations } from "@/api/mutations";
import { invalidate, keys } from "@/api/keys";
import { ErrorState } from "@/components/PageState";
import { EmptyState } from "@/components/ui/empty-state";
import { Skeleton } from "@/components/ui/skeleton";
import { cn, formatCurrency } from "@/lib/utils";
import { currentMonth, formatMonthShort } from "./budgetMonth";
import type { BudgetCalendarCell, BudgetCalendarRow } from "@/api/types";
import { AmountInput } from "./AmountInput";
import { Hint } from "@/fog-ui/fog/hint";
import { Table, TableBody, TableCell, TableFooter, TableHead, TableHeader, TableRow } from "@/fog-ui/fog/table";

// Year-at-a-glance grid: one row per budgeted category, one column per month,
// each cell showing actual over planned. Past and current months carry both
// numbers; future months only the plan. Red = over that month's budget.
// Clicking a monthly row's amount in this or a later month sets a one-month
// amount for it — planning ahead for a bigger December, say — and clearing it
// falls back to the ongoing budget.
export function BudgetCalendarView({ onSelectMonth }: {
  /** Jump the month view to the clicked column. */
  onSelectMonth: (month: string) => void;
}) {
  const qc = useQueryClient();
  const [year, setYear] = useState(() => new Date().getFullYear());
  const [editing, setEditing] = useState<{ categoryId: string; month: string } | null>(null);
  const { data, isLoading, error, refetch, isPlaceholderData } = useQuery({
    ...queries.budgetCalendar(year),
    placeholderData: keepPreviousData,
  });
  const setMonthAmount = useMutation({
    mutationFn: async ({ categoryId, month, planned }: { categoryId: string; month: string; planned: number | null }) => {
      if (planned == null) await mutations.stopBudgetLine({ month, category_id: categoryId, month_only: true });
      else await mutations.setBudgetLine({ month, category_id: categoryId, planned, mode: "month_only" });
    },
    onSuccess: () => invalidate(qc, keys.budget),
  });

  if (isLoading) return <Skeleton className="h-96 rounded-xl" />;
  if (error || !data) return <ErrorState title="Failed to load the budget calendar" onRetry={() => refetch()} />;

  const thisMonth = currentMonth();
  const groups = [
    { key: "monthly", label: "Monthly", rows: data.rows.filter((r) => r.period === "monthly") },
    { key: "yearly", label: "Yearly", rows: data.rows.filter((r) => r.period === "yearly") },
  ].filter(({ rows }) => rows.length > 0);

  return (
    <div className={cn("rounded-xl border bg-card", isPlaceholderData && "opacity-50 transition-opacity")}>
      <div className="flex items-center justify-between gap-3 border-b px-4 py-2">
        <div>
          <p className="text-sm font-medium">{year}</p>
          <p className="text-xs text-muted-foreground">Click this or a later month's amount to set a one-month budget for it.</p>
        </div>
        <div className="flex items-center gap-1">
          <Hint text="Previous year">
            <button
              type="button"
              aria-label="Previous year"
              onClick={() => setYear((y) => y - 1)}
              className="flex h-7 w-7 items-center justify-center rounded-md text-muted-foreground transition-colors hover:bg-accent hover:text-foreground"
            >
              <ChevronLeft size={14} />
            </button>
          </Hint>
          <Hint text="Next year">
            <button
              type="button"
              aria-label="Next year"
              onClick={() => setYear((y) => y + 1)}
              className="flex h-7 w-7 items-center justify-center rounded-md text-muted-foreground transition-colors hover:bg-accent hover:text-foreground"
            >
              <ChevronRight size={14} />
            </button>
          </Hint>
        </div>
      </div>

      {data.rows.length === 0 ? (
        <EmptyState
          title="Nothing budgeted this year"
          description="Set category budgets on the month view and they'll appear here."
          className="py-16"
        />
      ) : (
        <Table density="compact" inset={false} aria-label={`Budget for ${year}`}>
            <TableHeader>
              <TableRow hover={false}>
                <TableHead scope="col" className="sticky left-0 z-10 bg-card px-4 py-2">Category</TableHead>
                {data.months.map((m) => (
                  <TableHead
                    key={m}
                    scope="col"
                    className={cn("py-2 text-right", m === thisMonth && "bg-primary/5 text-primary")}
                  >
                    <button
                      type="button"
                      onClick={() => onSelectMonth(m)}
                      className="rounded px-1 tabular-nums hover:bg-accent focus-visible:outline-none focus-visible:ring-1 focus-visible:ring-primary"
                      title={`Open ${formatMonthShort(m)} in the month view`}
                    >
                      {formatMonthShort(m)}
                    </button>
                  </TableHead>
                ))}
              </TableRow>
            </TableHeader>
            <TableBody>
              {groups.map(({ key, label, rows }) => (
                <CalendarGroup
                  key={key}
                  label={label}
                  rows={rows}
                  months={data.months}
                  thisMonth={thisMonth}
                  editing={editing}
                  onEdit={setEditing}
                  onSetAmount={(categoryId, month, planned) => {
                    setEditing(null);
                    setMonthAmount.mutate({ categoryId, month, planned });
                  }}
                />
              ))}
            </TableBody>
            <TableFooter className="border-t-2">
              <TableRow hover={false}>
                <TableCell className="sticky left-0 z-10 bg-card px-4 py-2 font-semibold">Total</TableCell>
                {data.months.map((m) => (
                  <CalendarCell key={m} cell={data.totals[m]} month={m} thisMonth={thisMonth} emphasize />
                ))}
              </TableRow>
            </TableFooter>
          </Table>
      )}
    </div>
  );
}

function CalendarGroup({ label, rows, months, thisMonth, editing, onEdit, onSetAmount }: {
  label: string;
  rows: BudgetCalendarRow[];
  months: string[];
  thisMonth: string;
  editing: { categoryId: string; month: string } | null;
  onEdit: (cell: { categoryId: string; month: string } | null) => void;
  onSetAmount: (categoryId: string, month: string, planned: number | null) => void;
}) {
  return (
    <>
      <TableRow hover={false} className="bg-muted/30">
        <TableHead scope="rowgroup" colSpan={months.length + 1} className="sticky left-0 px-4 py-1 text-tiny font-semibold uppercase tracking-wide">
          {label}
        </TableHead>
      </TableRow>
      {rows.map((row) => (
        <TableRow key={row.category_id} hover={false}>
          <TableHead scope="row" className="sticky left-0 z-10 max-w-40 truncate bg-card px-4 py-1.5 text-xs font-medium text-foreground" title={row.category_name}>
            {row.category_name}
            {row.annual != null && (
              <span className="block text-tiny font-normal text-muted-foreground">{formatCurrency(row.annual, true)}/yr</span>
            )}
          </TableHead>
          {months.map((m) => {
            const isEditing = editing?.categoryId === row.category_id && editing.month === m;
            return isEditing ? (
              <TableCell key={m} className="px-1 py-1">
                <AmountInput
                  autoFocus
                  allowEmpty
                  value={row.months[m]?.override ? row.months[m]?.planned ?? null : null}
                  placeholder={row.months[m]?.planned != null ? String(row.months[m]?.planned) : ""}
                  label={`${row.category_name} budget for ${formatMonthShort(m)}`}
                  onCommit={(v) => onSetAmount(row.category_id, m, v)}
                  className="w-24"
                />
              </TableCell>
            ) : (
              <CalendarCell
                key={m}
                cell={row.months[m]}
                month={m}
                thisMonth={thisMonth}
                onEdit={row.period === "monthly" && m >= thisMonth
                  ? () => onEdit({ categoryId: row.category_id, month: m })
                  : undefined}
              />
            );
          })}
        </TableRow>
      ))}
    </>
  );
}

function CalendarCell({ cell, month, thisMonth, emphasize = false, onEdit }: {
  cell: BudgetCalendarCell | undefined;
  month: string;
  thisMonth: string;
  emphasize?: boolean;
  /** Makes the planned amount a button that opens an inline editor. */
  onEdit?: () => void;
}) {
  const isFuture = month > thisMonth;
  const planned = cell?.planned ?? null;
  const actual = cell?.actual ?? 0;
  const over = planned != null && planned > 0 && actual > planned;
  const override = cell?.override ?? false;
  const plannedLabel = planned != null ? formatCurrency(planned, true) : "—";
  const plannedNode = onEdit ? (
    <button
      type="button"
      onClick={onEdit}
      className={cn(
        "rounded px-0.5 hover:bg-accent hover:text-foreground focus-visible:outline-none focus-visible:ring-1 focus-visible:ring-primary",
        override && "font-medium text-primary",
      )}
      title={override ? "One-month amount — click to change or clear" : "Set a one-month amount"}
    >
      {plannedLabel}
    </button>
  ) : plannedLabel;

  return (
    <TableCell className={cn("py-1.5 text-right tabular-nums", month === thisMonth && "bg-primary/5")}>
      {isFuture ? (
        <span className="text-muted-foreground">{plannedNode}</span>
      ) : (
        <span className="inline-flex flex-col items-end leading-tight">
          <span className={cn(over && "text-negative", emphasize && "font-semibold")}>
            {formatCurrency(actual, true)}
          </span>
          <span className="text-tiny text-muted-foreground">
            {planned != null || onEdit ? <>of {plannedNode}</> : "unplanned"}
          </span>
        </span>
      )}
    </TableCell>
  );
}
