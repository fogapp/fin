/** Shared plumbing for the chart primitives. */
import { formatDate, formatMonthLabel } from "@/lib/utils";
import type { ChartTheme } from "./theme";

export interface SeriesDef {
  /** Data key in each row. Palette slot = position in the series array. */
  key: string;
  /** Display name (legend/tooltip); defaults to the key. */
  label?: string;
  /** Explicit color — use when a page shares one entity→color assignment
   *  (see assignSeriesColors) between a chart and other panels. */
  color?: string;
}

/** Something that happened at one x position, drawn as a dot on the chart's
 *  first series and spelled out in the tooltip. Several may share an x. */
export interface ChartMarker {
  /** Must equal a row's x value. */
  x: string;
  label: string;
  value: number;
}

/** Row key the marker dots are plotted under; never a real series. */
export const MARKER_KEY = "__marker";

/**
 * The markers as the tooltip looks them up: each repeated on the rows a few
 * pixels either side of its dot. A dense daily series is about a pixel per
 * day, so a pointer on the dot is usually on a neighboring day. Sparse
 * series get no spread.
 */
export function spreadMarkers(markers: readonly ChartMarker[], data: ChartRow[], xKey: string): ChartMarker[] {
  const reach = Math.floor(data.length / 150);
  const indexOf = new Map(data.map((row, i) => [String(row[xKey]), i]));
  return markers.flatMap((m) => {
    const at = indexOf.get(m.x);
    if (at == null) return [];
    return data.slice(Math.max(0, at - reach), at + reach + 1).map((row) => ({ ...m, x: String(row[xKey]) }));
  });
}

/** What click handlers receive: the x value plus the full data row. */
export interface ChartDatum {
  x: string;
  row: Record<string, unknown>;
}

export type ChartRow = Record<string, unknown>;

/** Tooltip header: months → "Mar 2026", ISO dates → "Mar 4, 2026". */
export function defaultTooltipLabel(s: string): string {
  if (/^\d{4}-\d{2}$/.test(s)) return `${formatMonthLabel(s)} ${s.slice(0, 4)}`;
  if (/^\d{4}-\d{2}-\d{2}$/.test(s)) return formatDate(s);
  return s;
}

/** "2026-03" → "Mar"; January shows the year; ISO dates show "MM-DD". */
export function defaultXTickFormat(v: unknown): string {
  const s = String(v);
  if (/^\d{4}-\d{2}$/.test(s)) return s.endsWith("-01") ? s.slice(0, 4) : formatMonthLabel(s);
  if (/^\d{4}-\d{2}-\d{2}$/.test(s)) return s.slice(5);
  return s;
}

export function defaultYFormat(v: number): string {
  const abs = Math.abs(v);
  if (abs >= 1000) return `$${(v / 1000).toFixed(0)}k`;
  return `$${v}`;
}

/** X values where the year changes vs. the previous point (reference lines). */
export function yearBoundaries(data: ChartRow[], xKey: string): string[] {
  const out: string[] = [];
  for (let i = 1; i < data.length; i++) {
    const prev = String(data[i - 1][xKey]).slice(0, 4);
    const cur = String(data[i][xKey]).slice(0, 4);
    if (/^\d{4}$/.test(cur) && prev !== cur) out.push(String(data[i][xKey]));
  }
  return out;
}

export function axisTick(theme: ChartTheme): { fontSize: number; fill: string } {
  return { fontSize: 10, fill: theme.muted };
}

/** Baseline props for a category (x) axis: themed ticks, no tick lines, themed
 * axis line. Shared by the chart primitives and any hand-built recharts
 * composition (NetWorth), so a theme or tick change lands everywhere at once. */
export function categoryAxisProps(theme: ChartTheme) {
  return {
    tick: axisTick(theme),
    tickLine: false,
    axisLine: { stroke: theme.axis },
  } as const;
}

/** Baseline props for a value (y) axis: themed ticks, no tick or axis lines. */
export function valueAxisProps(theme: ChartTheme) {
  return {
    tick: axisTick(theme),
    tickLine: false,
    axisLine: false,
  } as const;
}

/**
 * Legend props — icon carries the series color; the text wears normal ink,
 * never the series color.
 *
 * `matchSeriesOrder` turns off recharts' default alphabetical sort. Set it
 * wherever series order is itself information the reader has to follow —
 * a stack's bottom-to-top order — so scanning the legend and scanning the
 * chart walk the same list.
 */
export function legendProps(theme: ChartTheme, { matchSeriesOrder = false } = {}) {
  return {
    iconType: "plainline" as const,
    iconSize: 12,
    wrapperStyle: { fontSize: 10 },
    itemSorter: matchSeriesOrder ? null : ("value" as const),
    formatter: (value: string) => <span style={{ color: theme.muted }}>{value}</span>,
  };
}

export const MAX_SLOTS = 8;

/**
 * Enforce the fold rule: at most 8 series get palette slots; the rest are
 * summed into a single "Other" series (neutral gray), never a cycled hue.
 */
export function foldSeries(series: SeriesDef[], data: ChartRow[]): { series: SeriesDef[]; data: ChartRow[]; folded: boolean } {
  if (series.length <= MAX_SLOTS) return { series, data, folded: false };
  const kept = series.slice(0, MAX_SLOTS);
  const foldedKeys = series.slice(MAX_SLOTS).map((s) => s.key);
  const foldedData = data.map((row) => {
    const other = foldedKeys.reduce((sum, k) => sum + (typeof row[k] === "number" ? (row[k] as number) : 0), 0);
    return { ...row, __other: other };
  });
  return { series: [...kept, { key: "__other", label: "Other" }], data: foldedData, folded: true };
}

/** Color for slot `i`: an explicit series color wins; the fold slot ("Other")
 *  and anything past the 8 palette slots get the neutral gray. */
export function slotColor(theme: ChartTheme, series: SeriesDef[], i: number): string {
  const explicit = series[i]?.color;
  if (explicit) return explicit;
  if (series[i]?.key === "__other" || i >= MAX_SLOTS) return theme.neutral;
  return theme.series[i];
}

export type CurveMode = "auto" | "monotone" | "linear";

/**
 * Curve honesty: smoothing draws values between data points, so it is only
 * legitimate when the points are dense enough that the curve cannot deviate
 * meaningfully from the data (daily series). Sparse aggregates (monthly
 * totals) get straight segments — the line is a connector between discrete
 * values, and a smooth arc through 8 monthly points invents a shape the
 * data never had.
 */
export const DENSE_SERIES_THRESHOLD = 45;

export function curveFor(pointCount: number): "monotone" | "linear" {
  return pointCount >= DENSE_SERIES_THRESHOLD ? "monotone" : "linear";
}

// ── Fitted value scale ────────────────────────────────────────────────────────

/**
 * How a value axis picks its range. "zero" (recharts' default) always
 * includes 0, which is right for amounts that build up from nothing — monthly
 * spend, a stack's parts — because the bar or band height is the amount.
 * "fit" frames the data's own range, which is right for a level that drifts —
 * net worth, a balance, a price — where a $40k swing on a $1.2M line is the
 * story and a zero baseline flattens it into a single pixel row.
 */
export type ValueDomain = "zero" | "fit";

export interface ValueScale {
  domain: [number, number];
  ticks: number[];
  step: number;
}

/** 1, 2, 2.5 or 5 × a power of ten — the smallest one at or above `raw`. */
export function niceStep(raw: number): number {
  if (!(raw > 0)) return 1;
  const power = 10 ** Math.floor(Math.log10(raw));
  const fraction = raw / power;
  const nice = fraction <= 1 ? 1 : fraction <= 2 ? 2 : fraction <= 2.5 ? 2.5 : fraction <= 5 ? 5 : 10;
  return nice * power;
}

/**
 * A value axis framed on the data rather than on zero: the data's range with a
 * little headroom, widened to round tick steps. Zero is kept when the data
 * crosses it, or when it lies within half the data's range of it (framing out
 * such a small gap buys little and loses the honest baseline). Null when there
 * is nothing finite to frame.
 */
export function fitScale(values: readonly unknown[], tickCount = 5): ValueScale | null {
  const nums = values.filter((v): v is number => typeof v === "number" && Number.isFinite(v));
  if (nums.length === 0) return null;
  const min = Math.min(...nums);
  const max = Math.max(...nums);
  const span = max > min ? max - min : Math.abs(max) * 0.02 || 1;

  let lo = min - span * 0.08;
  let hi = max + span * 0.08;
  if (min >= 0 && (lo < 0 || min < span * 0.5)) lo = 0;
  if (max <= 0 && (hi > 0 || -max < span * 0.5)) hi = 0;
  if (hi <= lo) hi = lo + span;

  const step = niceStep((hi - lo) / Math.max(1, tickCount - 1));
  // Snap to the step, then clean float dust (0.1 + 0.2) off each tick.
  const decimals = Math.max(0, -Math.floor(Math.log10(step)) + 2);
  const clean = (v: number) => Number(v.toFixed(decimals));
  const first = clean(Math.floor(lo / step) * step);
  const last = clean(Math.ceil(hi / step) * step);
  const ticks: number[] = [];
  for (let i = 0; first + i * step <= last + step / 2; i++) ticks.push(clean(first + i * step));
  return { domain: [first, last], ticks, step };
}

/** Fraction digits a step needs to print exactly: 0.25 → 2, 5 → 0. */
function decimalsOf(step: number): number {
  for (let d = 0; d < 6; d++) {
    const scaled = step * 10 ** d;
    if (Math.abs(scaled - Math.round(scaled)) < 1e-6) return d;
  }
  return 6;
}

/** Compact unit Intl will pick for a value: 1, 1e3 (K), 1e6 (M), 1e9 (B). */
function compactUnit(v: number): number {
  const abs = Math.abs(v);
  if (abs >= 1e9) return 1e9;
  if (abs >= 1e6) return 1e6;
  if (abs >= 1e3) return 1e3;
  return 1;
}

/**
 * Compact currency tick labels ("$1.2M", "$1.25M") with just enough fraction
 * digits that neighbouring ticks never print the same — a fitted axis puts
 * ticks $5k apart on a $1.2M line, where a fixed "$1.2M" would repeat.
 */
export function scaleTickFormat(scale: Pick<ValueScale, "step">): (v: number) => string {
  return (v: number) => {
    const unit = compactUnit(v);
    const digits = v === 0 ? 0 : Math.min(3, decimalsOf(scale.step / unit));
    return new Intl.NumberFormat("en-US", {
      style: "currency", currency: "USD", notation: "compact",
      minimumFractionDigits: 0, maximumFractionDigits: digits,
    }).format(v);
  };
}
