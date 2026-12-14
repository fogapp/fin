import { describe, it, expect, beforeEach, vi } from "vitest";
import { screen, waitFor, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";

// The real PageHeader renders HeaderActions, which needs the AppShell's
// search-palette context; a stub keeps the section renderable standalone.
vi.mock("@/components/layout/PageHeader", () => ({
  PageHeader: ({ title, subtitle }: { title: string; subtitle?: string }) => (
    <div>
      <h1>{title}</h1>
      {subtitle && <p>{subtitle}</p>}
    </div>
  ),
}));

vi.mock("@/api/client", async () => {
  const actual = await vi.importActual<typeof import("@/api/client")>("@/api/client");
  return {
    ...actual,
    api: { get: vi.fn(), post: vi.fn(), patch: vi.fn(), put: vi.fn(), delete: vi.fn() },
  };
});

import { api } from "@/api/client";
import { renderWithClient } from "@/test/queryClient";
import type { AllocationData, RebalancePlan } from "@/api/types";
import { AllocationSection } from "./AllocationSection";

const apiMock = vi.mocked(api);

const UNSET: AllocationData = {
  as_of_date: "2026-11-30",
  total_value: 10000,
  targets_set: false,
  drift_band_pct: 5,
  targets: [],
  classes: [
    { asset_class: "Equity", value: 7000, current_pct: 70, target_pct: null, drift_pct: null, drift_value: null, out_of_band: false },
    { asset_class: "Fixed Income", value: 3000, current_pct: 30, target_pct: null, drift_pct: null, drift_value: null, out_of_band: false },
  ],
  out_of_band_count: 0,
};

const SET: AllocationData = {
  ...UNSET,
  targets_set: true,
  targets: [{ asset_class: "Equity", target_pct: 50 }, { asset_class: "Fixed Income", target_pct: 50 }],
  classes: [
    { asset_class: "Equity", value: 7000, current_pct: 70, target_pct: 50, drift_pct: 20, drift_value: 2000, out_of_band: true },
    { asset_class: "Fixed Income", value: 3000, current_pct: 30, target_pct: 50, drift_pct: -20, drift_value: -2000, out_of_band: true },
  ],
  out_of_band_count: 2,
};

const PLAN: RebalancePlan = {
  status: "rebalance",
  new_cash: 0,
  total_value: 10000,
  post_total: 10000,
  drift_band_pct: 5,
  trades: [
    {
      action: "sell", asset_class: "Equity", account_id: "a1", account_name: "Brokerage", tax_treatment: "taxable",
      tax_advantaged: false, security_id: "s1", security_label: "VTI", amount: 2000, quantity: 20,
      reason: "Harvests a loss.", short_term_gain: 0, long_term_gain: -200, basis_unknown: false,
      lots: [{ acquired_date: "2024-11-30", term: "long", quantity: 20, proceeds: 2000, cost_basis: 2200, gain: -200 }],
      wash_sale: { source: "recent_purchase", purchase_date: "2026-11-25", purchase_account: "Roth IRA", permanent: true },
    },
    {
      action: "buy", asset_class: "Fixed Income", account_id: "a1", account_name: "Brokerage", tax_treatment: "taxable",
      tax_advantaged: false, security_id: "s2", security_label: "BND", amount: 2000, quantity: null,
      reason: "Buy with the sale proceeds in Brokerage.", short_term_gain: 0, long_term_gain: 0, basis_unknown: false,
      lots: [], wash_sale: null,
    },
  ],
  totals: { sells: 2000, buys: 2000, short_term_gain: 0, long_term_gain: -200, total_gain: -200 },
  classes: [
    { asset_class: "Equity", before_value: 7000, after_value: 5000, after_pct: 50, target_pct: 50 },
    { asset_class: "Fixed Income", before_value: 3000, after_value: 5000, after_pct: 50, target_pct: 50 },
  ],
  warnings: ["A suggested loss sale has a purchase of the same security within 30 days."],
};

function route(allocation: AllocationData) {
  apiMock.get.mockImplementation(((path: string) =>
    Promise.resolve(path.startsWith("/allocation/plan") ? PLAN : allocation)) as never);
}

beforeEach(() => {
  apiMock.get.mockReset();
  apiMock.put.mockReset();
});

describe("AllocationSection", () => {
  it("collects a target per held class and only saves a mix that adds up to 100%", async () => {
    route(UNSET);
    apiMock.put.mockResolvedValue(SET as never);
    const user = userEvent.setup();
    renderWithClient(<AllocationSection />);

    const equity = await screen.findByLabelText("Equity target percent");
    const save = screen.getByRole("button", { name: "Save targets" });
    // No plan before targets exist.
    expect(screen.queryByText("Rebalance plan")).not.toBeInTheDocument();

    await user.type(equity, "60");
    await user.type(screen.getByLabelText("Fixed Income target percent"), "30");
    expect(save).toBeDisabled();
    expect(screen.getByText("Targets add up to 90.0%, not 100%.")).toBeInTheDocument();

    await user.type(screen.getByLabelText("Add a class"), "Cash{Enter}");
    await user.type(screen.getByLabelText("Cash target percent"), "10");
    expect(save).toBeEnabled();
    await user.click(save);

    await waitFor(() => expect(apiMock.put).toHaveBeenCalledWith("/allocation/targets", {
      targets: [
        { asset_class: "Equity", target_pct: 60 },
        { asset_class: "Fixed Income", target_pct: 30 },
        { asset_class: "Cash", target_pct: 10 },
      ],
      drift_band_pct: 5,
    }));
  });

  it("shows drift per class and the tax-aware plan", async () => {
    route(SET);
    const user = userEvent.setup();
    renderWithClient(<AllocationSection />);

    const drift = await screen.findByRole("table", { name: "Drift by asset class" });
    const equityRow = within(drift).getByText("Equity").closest("tr")!;
    expect(within(equityRow).getByText("+20.0 pts")).toBeInTheDocument();
    expect(within(equityRow).getByText("Outside band")).toBeInTheDocument();
    expect(within(equityRow).getByRole("img", { name: "Equity: 70.0% of 50.0% target" })).toBeInTheDocument();

    const trades = await screen.findByRole("table", { name: "Suggested trades" });
    expect(within(trades).getByText("VTI")).toBeInTheDocument();
    expect(within(trades).getByText(/the loss may be a wash sale, lost for good/)).toBeInTheDocument();
    expect(screen.getByText("Est. long-term gain").parentElement).toHaveTextContent("-$200.00");

    // New cash re-asks the plan with it.
    await user.type(screen.getByLabelText("New cash to invest"), "$2,500");
    await user.click(screen.getByRole("button", { name: "Update plan" }));
    await waitFor(() => expect(apiMock.get).toHaveBeenCalledWith("/allocation/plan?new_cash=2500"));
  });
});
