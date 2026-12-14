import { cn } from "@/lib/utils";
import { PILL, PILL_OFF, PILL_ON, PILL_SIZE, type PillSize } from "@/components/ui/pill";

// ── Segmented control ─────────────────────────────────────────────────────────
// A row of pills that picks one value: a filter, a setting, a period, an
// operator. It doesn't swap panels, so it isn't a tab strip: each pill is a
// toggle button, the chosen one pressed. When the choice swaps what shows
// below it, use fog-ui's tabs (`@/fog-ui/ui/tabs`) with `pillTab()` instead.

export interface SegmentOption<T extends string = string> {
  value: T;
  /** Usually a string; icon-only segments pass a node with an aria-label. */
  label: React.ReactNode;
  count?: number;
}

export function Segmented<T extends string>({ value, onChange, options, size = "md", className, "aria-label": ariaLabel }: {
  value: T;
  onChange: (value: T) => void;
  options: SegmentOption<T>[];
  size?: PillSize;
  className?: string;
  "aria-label"?: string;
}) {
  return (
    <div role="group" aria-label={ariaLabel} className={cn("flex items-center gap-1", className)}>
      {options.map((o) => (
        <button
          key={o.value}
          type="button"
          aria-pressed={value === o.value}
          onClick={() => onChange(o.value)}
          className={cn(PILL, PILL_SIZE[size], value === o.value ? PILL_ON : PILL_OFF)}
        >
          {o.label}
          {o.count != null && <span className="ml-1.5 text-xs opacity-70">{o.count}</span>}
        </button>
      ))}
    </div>
  );
}
