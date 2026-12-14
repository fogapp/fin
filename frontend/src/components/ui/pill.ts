import { cn } from "@/lib/utils";

// ── The pill ──────────────────────────────────────────────────────────────────
// The app's one active-state language for tab-like switchers: a primary-tinted
// pill on the active item, muted text elsewhere. Segmented (a choice: a filter,
// a setting, a period) draws it on buttons; tab strips draw it on fog-ui's
// TabsTrigger, through the classes below.

export type PillSize = "sm" | "md";

export const PILL = "rounded-lg font-medium transition-colors focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-primary";
export const PILL_SIZE: Record<PillSize, string> = { sm: "px-2.5 py-1 text-xs", md: "px-3 py-1.5 text-sm" };
export const PILL_ON = "bg-primary/10 text-primary";
export const PILL_OFF = "text-muted-foreground hover:bg-accent hover:text-foreground";

/** fog-ui's TabsList (variant="line") as a row of pills. */
export const PILL_TAB_LIST = "h-auto! items-center justify-start gap-1 p-0";

/**
 * fog-ui's TabsTrigger as a pill. shadcn's trigger brings its own active
 * look (and dark: rules for it), so the active pill is marked important.
 */
export function pillTab(size: PillSize = "md") {
  return cn(
    PILL,
    PILL_SIZE[size],
    "h-auto flex-none border-0 text-muted-foreground shadow-none after:hidden hover:bg-accent hover:text-foreground focus-visible:outline-none",
    "data-[state=active]:bg-primary/10! data-[state=active]:text-primary! data-[state=active]:shadow-none!",
  );
}

/**
 * The compact segmented group (charts' SegmentedToggle: a bordered, tinted
 * track) as a tab strip, for a view switch that swaps what sits below it.
 */
export const SEGMENT_TAB_LIST = "h-auto! inline-flex gap-0 rounded-lg border bg-muted/40 p-0.5";
export const SEGMENT_TAB = cn(
  "h-auto flex-none rounded-md border-0 px-2 py-0.5 text-caption font-medium leading-4 text-muted-foreground shadow-none transition-colors after:hidden hover:bg-accent hover:text-foreground",
  "focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-primary",
  "data-[state=active]:bg-primary/10! data-[state=active]:text-primary! data-[state=active]:shadow-none!",
);
