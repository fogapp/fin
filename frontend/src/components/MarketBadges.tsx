import { cn } from "@/lib/utils";
import { instrumentClassLabel, priceSourceLabel, priceAgeDays, priceIsStale, type StalenessPrice } from "@/lib/marketData";
import type { InstrumentClass } from "@/api/types";

export function InstrumentClassChip({ instrumentClass }: { instrumentClass: InstrumentClass }) {
  return (
    <span className="shrink-0 rounded-full bg-muted px-1.5 py-px text-micro font-medium uppercase tracking-wide text-muted-foreground">
      {instrumentClassLabel(instrumentClass)}
    </span>
  );
}

/** Price-age badge, hidden while the price is current. A price is stale once
 *  it has missed two trading sessions (two calendar days for crypto) — a
 *  weekend or a holiday in front of the last close is normal, a missed sync
 *  is not, and the old five-calendar-day allowance hid most of a week of
 *  them. Amber at first, red from ten days. Title carries the provider. */
export function StalenessBadge({ price, instrumentClass, className }: {
  price: StalenessPrice | null;
  instrumentClass?: InstrumentClass;
  className?: string;
}) {
  if (!price || !priceIsStale(price, instrumentClass)) return null;
  const age = priceAgeDays(price);

  return (
    <span
      title={price.source ? `Last price from ${priceSourceLabel(price.source)}` : "Price source unknown"}
      className={cn(
        "shrink-0 rounded-full px-1.5 py-px text-micro font-semibold uppercase tracking-wide",
        age >= 10 ? "bg-negative/10 text-negative" : "bg-warning/10 text-warning",
        className,
      )}
    >
      {age}d stale
    </span>
  );
}
