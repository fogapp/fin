/**
 * Fan chart — a projection's spread over time.
 *
 * Mark spec: one translucent band for the outer percentiles (the "fan"),
 * the median as a solid line in the same slot color, an optional straight-
 * line projection dashed in the next slot, and an optional horizontal target
 * (e.g. a FIRE number) as a muted dashed reference line with a direct label.
 * The y-axis always reaches the target, so "how far off is it" stays visible
 * even when every band sits below it.
 *
 * Rows carry `low`/`mid`/`high` (and optionally `line`) by key; the band is
 * drawn as a recharts range area over [low, high].
 */
import { useMemo } from "react";
import {
  ComposedChart, Area, Line, CartesianGrid, XAxis, YAxis, Tooltip, Legend, ReferenceLine, ResponsiveContainer,
} from "recharts";
import { formatCurrency } from "@/lib/utils";
import { useChartTheme } from "./theme";
import { TooltipRow, TooltipShell, type TooltipPayloadEntry } from "./ChartTooltip";
import { categoryAxisProps, legendProps, valueAxisProps } from "./common";

interface FanChartProps {
  data: object[];
  xKey: string;
  /** Keys of the band's lower edge, the median, and the upper edge. */
  low: string;
  mid: string;
  high: string;
  /** Optional straight-line (deterministic) series. */
  line?: string;
  labels: { band: string; mid: string; line?: string };
  /** Horizontal target line, e.g. the FIRE number. */
  target?: number | null;
  targetLabel?: string;
  height?: number;
  xTickFormat?: (v: string) => string;
  /** Tooltip header for an x value (e.g. "2041 · age 55"). */
  labelFormat?: (x: string) => string;
}

const compact = (v: number) => formatCurrency(v, true);

export function FanChart({
  data, xKey, low, mid, high, line, labels, target, targetLabel, height = 260, xTickFormat, labelFormat,
}: FanChartProps) {
  const theme = useChartTheme();
  const bandColor = theme.series[0];
  const lineColor = theme.series[1];

  const rows = useMemo(
    () => (data as Record<string, unknown>[]).map((r) => ({ ...r, __band: [r[low], r[high]] })),
    [data, low, high],
  );

  return (
    <ResponsiveContainer width="100%" height={height}>
      <ComposedChart data={rows}>
        <CartesianGrid vertical={false} stroke={theme.grid} strokeWidth={1} />
        <XAxis
          dataKey={xKey}
          {...categoryAxisProps(theme)}
          tickFormatter={(v: string) => (xTickFormat ? xTickFormat(String(v)) : String(v))}
          interval="preserveStartEnd"
          minTickGap={24}
        />
        <YAxis
          {...valueAxisProps(theme)}
          width={56}
          tickFormatter={compact}
          domain={[0, (dataMax: number) => Math.max(dataMax, (target ?? 0) * 1.05)]}
        />
        <Tooltip
          cursor={{ stroke: theme.muted, strokeWidth: 1, strokeDasharray: "3 3" }}
          isAnimationActive={false}
          content={<FanTooltip mid={mid} low={low} high={high} line={line} labels={labels} labelFormat={labelFormat} />}
        />
        <Legend {...legendProps(theme, { matchSeriesOrder: true })} />
        {target != null && target > 0 && (
          <ReferenceLine
            y={target}
            stroke={theme.muted}
            strokeDasharray="4 4"
            label={targetLabel ? { value: targetLabel, position: "insideTopLeft", fontSize: 10, fill: theme.muted } : undefined}
          />
        )}
        <Area
          dataKey="__band"
          name={labels.band}
          stroke="none"
          fill={bandColor}
          fillOpacity={0.18}
          activeDot={false}
          isAnimationActive={false}
        />
        <Line
          dataKey={mid}
          name={labels.mid}
          stroke={bandColor}
          strokeWidth={2}
          dot={false}
          activeDot={{ r: 3 }}
          isAnimationActive={false}
        />
        {line && (
          <Line
            dataKey={line}
            name={labels.line ?? line}
            stroke={lineColor}
            strokeWidth={1.5}
            strokeDasharray="5 4"
            dot={false}
            activeDot={{ r: 3 }}
            isAnimationActive={false}
          />
        )}
      </ComposedChart>
    </ResponsiveContainer>
  );
}

/** Reads the row itself rather than recharts' per-series entries, so the
 *  band shows as its two edges instead of an array. */
function FanTooltip({ active, payload, label, mid, low, high, line, labels, labelFormat }: {
  active?: boolean;
  payload?: ReadonlyArray<TooltipPayloadEntry>;
  label?: string | number;
  mid: string;
  low: string;
  high: string;
  line?: string;
  labels: FanChartProps["labels"];
  labelFormat?: (x: string) => string;
}) {
  const row = payload?.[0]?.payload;
  if (!active || !row) return null;
  const num = (k: string) => (typeof row[k] === "number" ? (row[k] as number) : null);
  const header = label != null ? (labelFormat ? labelFormat(String(label)) : String(label)) : undefined;

  return (
    <TooltipShell label={header}>
      <TooltipRow name="90th percentile" value={formatCurrency(num(high))} />
      <TooltipRow name={labels.mid} value={formatCurrency(num(mid))} strong />
      <TooltipRow name="10th percentile" value={formatCurrency(num(low))} />
      {line && <TooltipRow name={labels.line ?? line} value={formatCurrency(num(line))} />}
    </TooltipShell>
  );
}
