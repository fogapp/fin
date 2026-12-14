import { Fragment } from "react";
import { Card, CardContent } from "@/components/ui/card";
import { Table, TableBody, TableCell, TableHead, TableHeader, TableRow } from "@/fog-ui/fog/table";
import { formatCurrency } from "@/lib/utils";

interface Props {
  data: { month: string; amount: number }[];
  /** How many recent months to show (default 6) */
  limit?: number;
}

export function SpendByMonthTable({ data, limit = 6 }: Props) {
  const rows = [...data].reverse().slice(0, limit);

  return (
    <Card>
      <CardContent className="p-0">
        <Table aria-label="Spend by month">
          <TableHeader>
            <TableRow hover={false}>
              <TableHead scope="col">Month</TableHead>
              <TableHead scope="col" className="text-right">Spend</TableHead>
            </TableRow>
          </TableHeader>
          <TableBody>
            {rows.map(({ month, amount }, i, arr) => {
              const year     = month.slice(0, 4);
              const prevYear = i > 0 ? arr[i - 1].month.slice(0, 4) : year;
              const label    = new Date(month + "-02").toLocaleDateString("en-US", { month: "short" });
              return (
                <Fragment key={month}>
                  {i > 0 && year !== prevYear && (
                    <TableRow hover={false}>
                      <TableCell colSpan={2} className="py-2">
                        <div className="flex items-center gap-2">
                          <div className="h-px flex-1 bg-muted" />
                          <span className="text-xs text-muted-foreground">{year}</span>
                          <div className="h-px flex-1 bg-muted" />
                        </div>
                      </TableCell>
                    </TableRow>
                  )}
                  <TableRow hover={false}>
                    <TableCell className="text-muted-foreground">{label}</TableCell>
                    <TableCell className="text-right tabular-nums">{formatCurrency(amount)}</TableCell>
                  </TableRow>
                </Fragment>
              );
            })}
          </TableBody>
        </Table>
      </CardContent>
    </Card>
  );
}
