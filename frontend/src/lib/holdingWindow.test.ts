import { afterEach, describe, expect, it, vi } from "vitest";
import { incomeMarkers, sliceWindow } from "@/lib/holdingWindow";

const point = (date: string, value: number, net: number, income = 0) =>
  ({ date, value, net_contributions: net, income });

describe("sliceWindow", () => {
  afterEach(() => vi.useRealTimers());

  const series = [
    point("2024-01-01", 0, 0),
    point("2024-01-02", 1000, 1000),
    point("2025-06-01", 1500, 1200, 10),
    point("2026-03-01", 1800, 1200, 30),
    point("2026-06-01", 2000, 1500, 40),
  ];

  it("measures all time from the zero baseline", () => {
    const { rows, totals } = sliceWindow(series, "all");

    expect(rows).toHaveLength(5);
    expect(totals).toEqual({ contributed: 1500, change: 500, income: 40 });
    expect(rows.at(-1)).toMatchObject({ change_in_value: 500, total_return: 540 });
  });

  it("rebases a window to the last point on or before its first day", () => {
    vi.useFakeTimers();
    vi.setSystemTime(new Date(2026, 5, 1));
    // 1Y from 2025-06-01: that day's point is inside, so the baseline is the one before it.
    const { rows, totals } = sliceWindow(series, "1y");

    expect(rows[0].date).toBe("2024-01-02");
    expect(rows[0]).toMatchObject({ change_in_value: 0, total_return: 0 });
    // value +1,000, contributions +500, income +40
    expect(totals).toEqual({ contributed: 500, change: 500, income: 40 });
  });

  it("is empty with no history", () => {
    expect(sliceWindow([], "all")).toEqual({ rows: [], totals: null });
  });
});

describe("incomeMarkers", () => {
  const rows = [{ date: "2026-01-04" }, { date: "2026-01-11" }, { date: "2026-01-12" }];

  it("marks the day itself, or the weekly point that first includes it", () => {
    const markers = incomeMarkers(rows, [
      { date: "2026-01-06", amount: 5 }, { date: "2026-01-08", amount: 6 }, { date: "2026-01-12", amount: 7 },
    ]);

    expect(markers).toEqual([
      { x: "2026-01-11", label: "Dividend paid Jan 6, 2026", value: 5 },
      { x: "2026-01-11", label: "Dividend paid Jan 8, 2026", value: 6 },
      { x: "2026-01-12", label: "Dividend paid Jan 12, 2026", value: 7 },
    ]);
  });

  it("leaves out payments outside the window, its baseline included", () => {
    expect(incomeMarkers(rows, [
      { date: "2025-12-01", amount: 1 }, { date: "2026-01-04", amount: 2 }, { date: "2026-02-01", amount: 3 },
    ])).toEqual([]);
    expect(incomeMarkers([], [{ date: "2026-01-04", amount: 2 }])).toEqual([]);
  });
});
