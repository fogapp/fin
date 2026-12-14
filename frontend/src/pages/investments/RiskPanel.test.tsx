import { describe, it, expect, vi } from "vitest";
import { render, screen, within } from "@testing-library/react";
import type { PortfolioPerformanceData } from "@/api/types";

// recharts needs real layout; what this file checks is the data handed to the
// chart and the comparison table, so the chart is a structural marker.
vi.mock("@/components/charts", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/components/charts")>()),
  AreaChart: ({ data, series }: { data: object[]; series: { key: string; color?: string }[] }) => (
    <div data-testid="underwater" data-points={data.length} data-key={series[0].key} data-color={series[0].color} />
  ),
}));

import { RiskPanel } from "./RiskPanel";
import { LIGHT_SERIES } from "@/components/charts";

const PERFORMANCE: PortfolioPerformanceData = {
  from: "2025-11-30", to: "2026-11-30",
  start_value: 1000, end_value: 1100, net_external_flows: 0,
  twr_pct: 10, twr_annualized_pct: 10, xirr_pct: 9.5,
  risk: {
    volatility_pct: 14.23,
    max_drawdown: { pct: -18.4, peak_date: "2026-02-10", trough_date: "2026-04-08", recovery_date: null },
    current_drawdown_pct: -3.1,
  },
  drawdown_series: [
    { date: "2026-02-10", pct: 0 },
    { date: "2026-04-08", pct: -18.4 },
    { date: "2026-11-30", pct: -3.1 },
  ],
  benchmarks: [{
    symbol: "SPY", label: "S&P 500", twr_pct: 12.5,
    risk: {
      volatility_pct: 16.0,
      max_drawdown: { pct: -9.9, peak_date: "2026-03-01", trough_date: "2026-03-20", recovery_date: "2026-05-01" },
      current_drawdown_pct: 0,
    },
  }],
};

function cellsFor(label: string): string[] {
  const row = screen.getByText(label).closest("tr")!;
  return within(row).getAllByRole("cell").slice(1).map((c) => c.textContent ?? "");
}

describe("RiskPanel", () => {
  it("draws the underwater curve in the loss color", () => {
    render(<RiskPanel performance={PERFORMANCE} period="1Y" />);
    const chart = screen.getByTestId("underwater");
    expect(chart).toHaveAttribute("data-points", "3");
    expect(chart).toHaveAttribute("data-key", "Drawdown");
    expect(chart.getAttribute("data-color")).not.toBe(LIGHT_SERIES[0]);
  });

  it("compares the portfolio with each benchmark", () => {
    render(<RiskPanel performance={PERFORMANCE} period="1Y" />);
    const table = screen.getByRole("table", { name: "Risk metrics" });
    expect(within(table).getAllByRole("columnheader").map((h) => h.textContent)).toEqual(["Metric", "Portfolio", "SPY"]);

    expect(cellsFor("Return (TWR)")).toEqual(["+10.0%", "+12.5%"]);
    expect(cellsFor("Volatility (ann.)")).toEqual(["14.2%", "16.0%"]);
    expect(cellsFor("Max drawdown")).toEqual(["-18.4%", "-9.9%"]);
    expect(cellsFor("Recovered")).toEqual(["Not recovered", "May 1, 2026"]);
    expect(cellsFor("Current drawdown")).toEqual(["-3.1%", "0.0%"]);
  });

  it("shows placeholders when the period is too short to measure", () => {
    const short: PortfolioPerformanceData = {
      ...PERFORMANCE,
      risk: { volatility_pct: null, max_drawdown: null, current_drawdown_pct: null },
      drawdown_series: [],
      benchmarks: [],
    };
    render(<RiskPanel performance={short} period="YTD" />);

    expect(screen.queryByTestId("underwater")).toBeNull();
    expect(screen.getByText(/Not enough history/)).toBeInTheDocument();
    expect(cellsFor("Volatility (ann.)")).toEqual(["—"]);
    expect(cellsFor("Peak → trough")).toEqual(["—"]);
    expect(cellsFor("Recovered")).toEqual(["—"]);
  });
});
