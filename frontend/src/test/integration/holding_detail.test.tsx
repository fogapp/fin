import { describe, it, expect, beforeEach, vi } from "vitest";
import { screen, within } from "@testing-library/react";

vi.mock("@simplewebauthn/browser", () => ({
  startRegistration: vi.fn(),
  startAuthentication: vi.fn(),
}));

vi.mock("@/api/client", async () => {
  const actual = await vi.importActual<typeof import("@/api/client")>("@/api/client");
  return {
    ...actual,
    api: { get: vi.fn(), post: vi.fn(), patch: vi.fn(), delete: vi.fn() },
  };
});

import { api, clearToken } from "@/api/client";
import { renderApp } from "@/test/renderApp";
import type { SecurityHolding } from "@/api/types";

const apiMock = vi.mocked(api);

const ME_PAYLOAD = {
  user: { id: "u1", email: "x", name: "X" },
  household: { id: "h1", name: "H", role: "admin" },
};

const SECURITY = { id: "sec-vti", ticker: "VTI", name: "Vanguard Total Market", cusip: null, security_type: "ETF", instrument_class: "etf" as const, display_name: "VTI — Vanguard Total Market", slug: null };

const HOLDING: SecurityHolding = {
  ...SECURITY,
  history: {
    security_id: "sec-vti",
    from: "2025-01-01",
    to: "2026-06-30",
    priced: true,
    summary: {
      value: 12_000, carried_in: 0, purchases: 11_000, sales: 1_000, transfers_in: 0, transfers_out: 0,
      other_flows: 0, net_contributions: 10_000, change_in_value: 2_000, income: 300, total_return: 2_300,
      twr_pct: 18.4, twr_annualized_pct: 12.1, xirr_pct: 11.7,
    },
    series: [
      { date: "2025-01-01", value: 0, net_contributions: 0, income: 0 },
      { date: "2025-01-02", value: 10_000, net_contributions: 10_000, income: 0 },
      { date: "2026-06-30", value: 12_000, net_contributions: 10_000, income: 300 },
    ],
    income_by_year: [{ year: 2025, amount: 120 }, { year: 2026, amount: 180 }],
    income_events: [{ date: "2025-12-15", amount: 120 }, { date: "2026-06-30", amount: 180 }],
    by_account: [
      { account_id: "a1", account_name: "Brokerage", value: 8_000, net_contributions: 7_000, change_in_value: 1_000, income: 200 },
      { account_id: "a2", account_name: "Roth IRA", value: 4_000, net_contributions: 3_000, change_in_value: 1_000, income: 100 },
    ],
  },
};

let holding: SecurityHolding = HOLDING;

beforeEach(() => {
  clearToken();
  sessionStorage.clear();
  holding = HOLDING;
  apiMock.get.mockReset();
  vi.stubGlobal("fetch", vi.fn());
  apiMock.get.mockImplementation(async (path: string) => {
    if (path === "/me") return ME_PAYLOAD as never;
    if (path === "/preferences") return { data: {} } as never;
    if (path === "/market/VTI/holding") return holding as never;
    if (path === "/market/sec-fund/holding") return holding as never;
    if (path === "/market/VTI") return { ...SECURITY, position: null, recent_transactions: [] } as never;
    return [] as never;
  });
});

describe("Holding detail", () => {
  it("shows value, contributions, change in value and dividends", async () => {
    renderApp({ initialPath: "/holdings/VTI", initialToken: "tok" });

    expect(await screen.findByText("VTI — Vanguard Total Market")).toBeInTheDocument();
    expect(screen.getByText("Value vs. Net Contributions")).toBeInTheDocument();
    expect(screen.getByText("Dividends by Year")).toBeInTheDocument();

    const breakdown = screen.getByText("Where the Value Came From").parentElement!;
    expect(within(breakdown).getByText("Net contributions")).toBeInTheDocument();
    expect(within(breakdown).getByText("$10,000.00")).toBeInTheDocument();
    expect(within(breakdown).getByText("$2,300.00")).toBeInTheDocument();

    expect(screen.getByText("Roth IRA")).toBeInTheDocument();
    expect(apiMock.get).toHaveBeenCalledWith("/investment_transactions?security_id=sec-vti&limit=all");
  });

  it("shows a private fund's money without calling it lost", async () => {
    holding = {
      ...HOLDING, id: "sec-fund", ticker: null, name: "Private Fund LP", display_name: "Private Fund LP",
      history: {
        ...HOLDING.history,
        priced: false,
        summary: { ...HOLDING.history.summary!, value: 0, change_in_value: -10_000, total_return: -9_700, twr_pct: null, twr_annualized_pct: null, xirr_pct: null },
        series: HOLDING.history.series.map((p) => ({ ...p, value: 0 })),
      },
    };
    renderApp({ initialPath: "/holdings/sec-fund", initialToken: "tok" });

    expect(await screen.findByText("Private Fund LP")).toBeInTheDocument();
    expect(screen.getByText("Money In and Out")).toBeInTheDocument();
    expect(screen.getByText("Dividends by Year")).toBeInTheDocument();
    expect(screen.getByText(/Nothing has reported a price/)).toBeInTheDocument();
    expect(screen.queryByText("Total return")).toBeNull();
    expect(screen.queryByText(/-\$10,000|-\$10K/)).toBeNull();
  });

  it("explains an instrument the household never held", async () => {
    holding = { ...HOLDING, history: { ...HOLDING.history, from: null, summary: null, series: [], income_by_year: [], income_events: [], by_account: [] } };
    renderApp({ initialPath: "/holdings/VTI", initialToken: "tok" });

    expect(await screen.findByText("No history for VTI")).toBeInTheDocument();
    expect(screen.getByRole("button", { name: "Open market data" })).toBeInTheDocument();
  });
});
