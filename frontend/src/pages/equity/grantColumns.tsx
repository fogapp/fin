import { Badge } from "@/components/ui/badge";
import { formatCurrency, formatDate } from "@/lib/utils";
import type { EquityGrant } from "@/api/types";
import type { Column } from "@/fog-ui/fog/data-table";

export const TYPE_LABEL: Record<string, string> = { iso: "ISO", nso: "NSO", rsu: "RSU", rsa: "RSA" };

export const isOption = (g: EquityGrant) => g.grant_type === "iso" || g.grant_type === "nso";

/** Vested and unvested value, recomputed client-side at a what-if price when one is set. */
function grantValues(g: EquityGrant, whatIfPrice: number | null) {
  const perShare = (qty: number, price: number) =>
    isOption(g) ? Math.max(price - (g.strike_price ?? 0), 0) * qty : price * qty;
  return {
    vested: whatIfPrice != null ? perShare(g.vested_quantity, whatIfPrice) : g.vested_value,
    unvested: whatIfPrice != null ? perShare(g.unvested_quantity, whatIfPrice) : g.unvested_value,
  };
}

/** A company's grants as table columns; each row opens onto its GrantDetail. */
export function grantColumns(whatIfPrice: number | null): Column<EquityGrant>[] {
  return [
    {
      key: "grant",
      header: "Grant",
      truncate: true,
      cell: (g) => {
        const expired = g.expiration_date != null && g.expiration_date < new Date().toISOString().slice(0, 10);
        return (
          <span className="flex min-w-0 items-center gap-2">
            <Badge variant={isOption(g) ? "default" : "outline"}>{TYPE_LABEL[g.grant_type]}</Badge>
            <span className="truncate font-medium">{g.label ?? formatDate(g.grant_date)}</span>
            {g.double_trigger && <Badge variant="outline">2-trigger</Badge>}
            {expired && <Badge variant="destructive">Expired</Badge>}
          </span>
        );
      },
    },
    {
      key: "shares",
      header: "Shares",
      className: "w-[16%] tabular-nums text-muted-foreground",
      cell: (g) => g.quantity.toLocaleString(),
    },
    {
      key: "vested",
      header: "Vested",
      className: "w-[16%]",
      cell: (g) => {
        const vestedPct = g.quantity > 0 ? (g.vested_quantity / g.quantity) * 100 : 0;
        return (
          <span className="flex items-center gap-2">
            <span className="h-1.5 w-16 overflow-hidden rounded-full bg-muted">
              <span className="block h-full rounded-full bg-primary" style={{ width: `${Math.min(vestedPct, 100)}%` }} />
            </span>
            <span className="tabular-nums text-xs text-muted-foreground">{vestedPct.toFixed(0)}%</span>
          </span>
        );
      },
    },
    {
      key: "strike",
      header: "Strike",
      className: "w-[14%] tabular-nums text-muted-foreground",
      cell: (g) => (isOption(g) && g.strike_price != null ? formatCurrency(g.strike_price) : "—"),
    },
    {
      key: "value",
      header: `Value${whatIfPrice != null ? ` @ ${formatCurrency(whatIfPrice)}` : ""}`,
      numeric: true,
      className: "w-[20%]",
      cellClassName: "font-medium",
      cell: (g) => {
        const { vested, unvested } = grantValues(g, whatIfPrice);
        return (
          <>
            {vested != null ? formatCurrency(vested) : "—"}
            {unvested != null && unvested > 0 && (
              <span className="block text-xs font-normal text-muted-foreground">
                +{formatCurrency(unvested)} unvested
              </span>
            )}
          </>
        );
      },
    },
  ];
}
