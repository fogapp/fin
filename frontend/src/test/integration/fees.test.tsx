import { describe, it, expect, beforeEach, vi } from "vitest";
import { screen, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";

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
import type { FeesData } from "@/api/types";

const apiMock = vi.mocked(api);

const ME_PAYLOAD = {
  user: { id: "u1", email: "x", name: "X" },
  household: { id: "h1", name: "H", role: "admin" },
};

const FEES: FeesData = {
  from: "2025-12-01",
  to: "2026-11-30",
  totals: { paid: 320.12, refunded: 35, net: 285.12, avoidable: 65.62, count: 4 },
  by_kind: [
    { kind: "advisory", label: "Advisory and account fees", group: "investing", avoidable: false,
      hint: "Charged inside the brokerage account, so they never show on a bank statement.",
      count: 1, total: 250, refunded: 0, last_date: "2026-10-01" },
    { kind: "interest", label: "Interest charged", group: "interest", avoidable: true,
      hint: "Interest on a carried card balance. Paying the statement balance in full stops it.",
      count: 1, total: 61.12, refunded: 0, last_date: "2026-11-02" },
    { kind: "foreign_transaction", label: "Foreign transaction fees", group: "banking", avoidable: true,
      hint: "Usually about 3% of each purchase abroad.", count: 1, total: 4.5, refunded: 0, last_date: "2026-10-03" },
    { kind: "overdraft", label: "Overdraft fees", group: "banking", avoidable: true, hint: null,
      count: 1, total: 0, refunded: 35, last_date: "2026-09-14" },
  ],
  by_account: [
    { account_id: "a-brok", account_name: "Brokerage", count: 1, total: 250 },
    { account_id: "a-card", account_name: "Sapphire", count: 2, total: 65.62 },
  ],
  monthly: [
    { month: "2026-09", banking: 0, interest: 0, investing: 0 },
    { month: "2026-10", banking: 4.5, interest: 0, investing: 250 },
    { month: "2026-11", banking: 0, interest: 61.12, investing: 0 },
  ],
  items: [
    { id: "c1", source: "cash", kind: "interest", label: "Interest charged", group: "interest", refund: false,
      date: "2026-11-02", description: "PURCHASE INTEREST CHARGE", amount: 61.12,
      account_id: "a-card", account_name: "Sapphire", security_ticker: null },
    { id: "c2", source: "cash", kind: "foreign_transaction", label: "Foreign transaction fees", group: "banking",
      refund: false, date: "2026-10-03", description: "FOREIGN TRANSACTION FEE", amount: 4.5,
      account_id: "a-card", account_name: "Sapphire", security_ticker: null },
    { id: "i1", source: "investment", kind: "advisory", label: "Advisory and account fees", group: "investing",
      refund: false, date: "2026-10-01", description: "Quarterly advisory fee", amount: 250,
      account_id: "a-brok", account_name: "Brokerage", security_ticker: null },
    { id: "c3", source: "cash", kind: "overdraft", label: "Overdraft fees", group: "banking", refund: true,
      date: "2026-09-16", description: "OVERDRAFT FEE REFUND", amount: -35,
      account_id: "a-chk", account_name: "Checking", security_ticker: null },
  ],
  items_truncated: false,
};

function mockRoutes(fees: FeesData = FEES) {
  apiMock.get.mockImplementation(async (path: string) => {
    if (path === "/me") return ME_PAYLOAD as never;
    if (path === "/preferences") return { data: {} } as never;
    if (path.startsWith("/fees")) return fees as never;
    return [] as never;
  });
}

beforeEach(() => {
  clearToken();
  sessionStorage.clear();
  apiMock.get.mockReset();
  mockRoutes();
});

describe("Cashflow: fees", () => {
  it("totals the period's fees and flags the avoidable ones", async () => {
    renderApp({ initialPath: "/cashflow#section=fees", initialToken: "tok" });

    expect(await screen.findByRole("heading", { name: "Fees" })).toBeInTheDocument();
    expect(await screen.findByText("$285.12")).toBeInTheDocument();
    // Avoidable, and again as the card account's total.
    expect(screen.getAllByText("$65.62")).toHaveLength(2);

    const byType = screen.getByRole("table", { name: "Fees by type" });
    expect(within(byType).getByText("Foreign transaction fees")).toBeInTheDocument();
    expect(within(byType).getAllByText("Avoidable")).toHaveLength(3);
    expect(within(byType).getByText(/Paying the statement balance in full/)).toBeInTheDocument();

    const rows = screen.getByRole("table", { name: "Fee transactions" });
    expect(within(rows).getByText("+$35.00")).toBeInTheDocument();
    expect(apiMock.get).toHaveBeenCalledWith(expect.stringMatching(/^\/fees/));
  });

  it("narrows the fee list to a type when its row is clicked", async () => {
    const user = userEvent.setup();
    renderApp({ initialPath: "/cashflow#section=fees", initialToken: "tok" });

    const byType = await screen.findByRole("table", { name: "Fees by type" });
    await user.click(within(byType).getByText("Interest charged"));

    const rows = screen.getByRole("table", { name: "Fee transactions" });
    expect(within(rows).getByText("PURCHASE INTEREST CHARGE")).toBeInTheDocument();
    expect(within(rows).queryByText("FOREIGN TRANSACTION FEE")).not.toBeInTheDocument();

    await user.click(screen.getByRole("button", { name: /Show all fees/ }));
    expect(within(screen.getByRole("table", { name: "Fee transactions" })).getByText("FOREIGN TRANSACTION FEE")).toBeInTheDocument();
  });

  it("explains what it looks for when there are no fees", async () => {
    mockRoutes({ ...FEES, totals: { paid: 0, refunded: 0, net: 0, avoidable: 0, count: 0 },
                 by_kind: [], by_account: [], items: [] });
    renderApp({ initialPath: "/cashflow#section=fees", initialToken: "tok" });

    expect(await screen.findByText("No fees in this period")).toBeInTheDocument();
  });
});
