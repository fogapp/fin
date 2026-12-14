import { describe, it, expect, vi } from "vitest";
import { render, screen } from "@testing-library/react";

// Capture what the chart hands recharts: the rows (to check the band's
// [low, high] pairs), each mark's name/key, and the target line.
let chartRows: Record<string, unknown>[] = [];

vi.mock("recharts", () => ({
  ComposedChart: ({ children, data }: { children?: React.ReactNode; data: Record<string, unknown>[] }) => {
    chartRows = data;
    return <div data-testid="composed-chart">{children}</div>;
  },
  Line: ({ name, dataKey, strokeDasharray }: { name?: string; dataKey: string; strokeDasharray?: string }) => (
    <div data-testid="line" data-name={name} data-key={dataKey} data-dashed={strokeDasharray ? "yes" : "no"} />
  ),
  Area: ({ name, dataKey }: { name?: string; dataKey: string }) => <div data-testid="area" data-name={name} data-key={dataKey} />,
  CartesianGrid: () => null,
  XAxis: () => null,
  YAxis: () => null,
  Tooltip: () => null,
  Legend: () => <div data-testid="legend" />,
  ReferenceLine: ({ y, label }: { y?: number; label?: { value: string } }) => (
    <div data-testid="ref-line" data-y={y} data-label={label?.value} />
  ),
  ResponsiveContainer: ({ children }: { children?: React.ReactNode }) => <div>{children}</div>,
}));

import { FanChart } from "./FanChart";

const SERIES = [
  { year: 2026, p10: 100, p50: 100, p90: 100, deterministic: 100 },
  { year: 2027, p10: 90, p50: 110, p90: 130, deterministic: 108 },
];

describe("FanChart", () => {
  it("draws the band as a [low, high] range, the median, and a dashed straight line", () => {
    render(
      <FanChart
        data={SERIES} xKey="year" low="p10" mid="p50" high="p90" line="deterministic"
        labels={{ band: "10th–90th percentile", mid: "Median", line: "Straight-line" }}
      />,
    );

    expect(screen.getByTestId("area")).toHaveAttribute("data-name", "10th–90th percentile");
    expect(chartRows.map((r) => r.__band)).toEqual([[100, 100], [90, 130]]);
    const lines = screen.getAllByTestId("line");
    expect(lines.map((l) => [l.dataset.name, l.dataset.dashed])).toEqual([["Median", "no"], ["Straight-line", "yes"]]);
    expect(screen.queryByTestId("ref-line")).toBeNull();
  });

  it("draws the target as a labelled reference line", () => {
    render(
      <FanChart
        data={SERIES} xKey="year" low="p10" mid="p50" high="p90"
        labels={{ band: "Band", mid: "Median" }}
        target={1_500_000} targetLabel="FIRE number $1.5M"
      />,
    );

    const ref = screen.getByTestId("ref-line");
    expect(ref).toHaveAttribute("data-y", "1500000");
    expect(ref).toHaveAttribute("data-label", "FIRE number $1.5M");
    expect(screen.getAllByTestId("line")).toHaveLength(1);
  });
});
