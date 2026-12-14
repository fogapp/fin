import { describe, it, expect, beforeEach, vi } from "vitest";
import { screen, waitFor, fireEvent, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";

vi.mock("@simplewebauthn/browser", () => ({
  startRegistration: vi.fn(),
  startAuthentication: vi.fn(),
}));

vi.mock("@/api/client", async () => {
  const actual = await vi.importActual<typeof import("@/api/client")>("@/api/client");
  return {
    ...actual,
    api: { get: vi.fn(), post: vi.fn(), put: vi.fn(), patch: vi.fn(), delete: vi.fn() },
  };
});

import { api } from "@/api/client";
import { renderApp } from "@/test/renderApp";
import type { AccountWithStats, RetirementProjection, SavingsGoal } from "@/api/types";

const apiMock = vi.mocked(api);

const ME_PAYLOAD = {
  user: { id: "u1", email: "x", name: "X" },
  household: { id: "h1", name: "H", role: "admin" },
};

const PROJECTION: RetirementProjection = {
  assumptions: {
    persisted: true,
    annual_spending: null,
    annual_contribution: 40000,
    withdrawal_rate: 4,
    expected_real_return: 5,
    return_volatility: 15,
    target_retirement_age: 55,
    include_home_equity: false,
    members: [{ name: "Alex", birth_year: 1986, age: 40 }],
  },
  defaults: { annual_spending: 60000, annual_contribution: 38000, from: "2025-11-01", to: "2026-10-31" },
  inputs: {
    annual_spending: 60000,
    annual_spending_source: "trailing",
    annual_contribution: 40000,
    annual_contribution_source: "plan",
    starting_balance: 500000,
    net_worth: 800000,
    home_equity: 300000,
    current_age: 40,
  },
  results: {
    fire_number: 1500000,
    progress_percent: 33.3,
    years_to_fi: 12,
    fi_year: 2038,
    fi_age: 52,
    coast_fire_number: 721525.65,
    coast_fire_reached: false,
    success_probability: 73.4,
    probability_year: 2041,
    years_to_target: 15,
    horizon_years: 15,
    paths: 1000,
    seed: 20261201,
  },
  series: [
    { year: 2026, age: 40, deterministic: 500000, p10: 500000, p50: 500000, p90: 500000 },
    { year: 2027, age: 41, deterministic: 565000, p10: 477268, p50: 571726, p90: 667312 },
  ],
};

const GOAL: SavingsGoal = {
  id: "g1",
  name: "Emergency fund",
  target_amount: 30000,
  target_date: "2027-11-30",
  reached_at: null,
  created_at: "2026-06-01T00:00:00Z",
  current_amount: 12000,
  remaining_amount: 18000,
  percent: 40,
  monthly_contribution_rate: 900,
  projected_completion: "2028-07",
  required_monthly: 1500,
  status: "behind",
  contribution_history: [{ month: "2026-10", amount: 400 }],
  accounts: [{
    id: "l1", account_id: "a1", account_name: "HYSA", allocation: "fixed",
    fixed_amount: 20000, share_percent: null, balance: 12000, counted: 12000,
  }],
};

const ACCOUNTS = [
  { id: "a1", name: "HYSA", kind: "standard", broker_name: "Ally", account_number: "1111", hidden: false },
  { id: "a2", name: "Mom's account", kind: "external", broker_name: null, account_number: "ext-1", hidden: false },
] as unknown as AccountWithStats[];

let goals: SavingsGoal[] = [GOAL];

beforeEach(() => {
  goals = [GOAL];
  apiMock.get.mockReset();
  apiMock.post.mockReset();
  apiMock.put.mockReset();
  apiMock.patch.mockReset();
  apiMock.delete.mockReset();
  vi.stubGlobal("fetch", vi.fn());

  apiMock.post.mockResolvedValue(GOAL as never);
  apiMock.put.mockResolvedValue(PROJECTION as never);
  apiMock.patch.mockResolvedValue(GOAL as never);
  apiMock.delete.mockResolvedValue({} as never);

  apiMock.get.mockImplementation(async (path: string) => {
    if (path === "/me") return ME_PAYLOAD as never;
    if (path === "/preferences") return { data: {} } as never;
    if (path === "/planning/retirement") return PROJECTION as never;
    if (path === "/planning/goals") return goals as never;
    if (path === "/accounts") return ACCOUNTS as never;
    return [] as never;
  });
});

describe("Planning — retirement", () => {
  it("shows the headline figures and where the inputs came from", async () => {
    renderApp({ initialPath: "/planning", initialToken: "tok" });

    expect(await screen.findByText("FIRE number")).toBeInTheDocument();
    expect(screen.getAllByText("$1.5M").length).toBeGreaterThan(0);
    expect(screen.getByText("33%")).toBeInTheDocument();
    expect(screen.getByText("2038 (age 52)")).toBeInTheDocument();
    expect(screen.getByText("Chance by age 55")).toBeInTheDocument();
    expect(screen.getByText("73%")).toBeInTheDocument();
    expect(screen.getByText(/less \$300,000\.00 of home equity/)).toBeInTheDocument();
    expect(screen.getByText(/1,000 simulated paths at 5% ± 15% real/)).toBeInTheDocument();
  });

  it("offers the horizons shorter than the projection's own", async () => {
    renderApp({ initialPath: "/planning", initialToken: "tok" });

    const toggle = await screen.findByRole("group", { name: "Projection horizon" });
    const labels = () => within(toggle).getAllByRole("button").map((b) => b.textContent);
    expect(labels()).toEqual(["5Y", "10Y", "15Y"]);
    expect(within(toggle).getByRole("button", { name: "15Y" })).toHaveAttribute("aria-pressed", "true");

    fireEvent.click(within(toggle).getByRole("button", { name: "5Y" }));
    expect(within(toggle).getByRole("button", { name: "5Y" })).toHaveAttribute("aria-pressed", "true");
  });

  it("shows the trailing default as the placeholder and saves blanks as null", async () => {
    renderApp({ initialPath: "/planning", initialToken: "tok" });

    const spending = await screen.findByLabelText("Spending / year");
    expect(spending).toHaveValue(null);
    expect(spending).toHaveAttribute("placeholder", "$60,000.00 (last 12 months)");
    expect(screen.getByLabelText("Saving / year")).toHaveValue(40000);
    expect(screen.getByLabelText("Person 1 birth year")).toHaveValue(1986);

    fireEvent.change(screen.getByLabelText("Retire at age"), { target: { value: "50" } });
    fireEvent.click(screen.getByLabelText("Count home equity"));
    fireEvent.click(screen.getByRole("button", { name: "Save plan" }));

    await waitFor(() => {
      expect(apiMock.put).toHaveBeenCalledWith("/planning/retirement", {
        annual_spending: null,
        annual_contribution: 40000,
        withdrawal_rate: 4,
        expected_real_return: 5,
        return_volatility: 15,
        target_retirement_age: 50,
        include_home_equity: true,
        members: [{ name: "Alex", birth_year: 1986 }],
      });
    });
  });
});

describe("Planning — savings goals", () => {
  it("lists goals with progress, status and what the date needs", async () => {
    renderApp({ initialPath: "/planning#section=goals", initialToken: "tok" });

    expect(await screen.findByText("Emergency fund")).toBeInTheDocument();
    expect(screen.getByText("Behind")).toBeInTheDocument();
    expect(screen.getByRole("progressbar", { name: "Emergency fund progress" })).toHaveAttribute("aria-valuenow", "40");
    expect(screen.getByText(/done by July 2028/)).toBeInTheDocument();
    expect(screen.getByText(/Needs/)).toHaveTextContent("Needs $1,500.00/mo to hit the date");
    expect(screen.getByText(/up to \$20K/)).toBeInTheDocument();
  });

  it("shows an empty state with a create action when there are no goals", async () => {
    goals = [];
    renderApp({ initialPath: "/planning#section=goals", initialToken: "tok" });

    expect(await screen.findByText("No savings goals yet.")).toBeInTheDocument();
    expect(screen.getByRole("button", { name: /New goal/ })).toBeInTheDocument();
  });

  it("creates a goal funded by a share of an account", async () => {
    goals = [];
    const user = userEvent.setup();
    renderApp({ initialPath: "/planning#section=goals", initialToken: "tok" });

    await user.click(await screen.findByRole("button", { name: /New goal/ }));
    const dialog = await screen.findByRole("dialog");
    fireEvent.change(within(dialog).getByLabelText(/Name/), { target: { value: "Vacation" } });
    fireEvent.change(within(dialog).getByLabelText(/Target amount/), { target: { value: "5000" } });

    await user.click(within(dialog).getByLabelText("Account"));
    expect(screen.queryByText("Mom's account")).toBeNull(); // external accounts can't fund a goal
    await user.click(await screen.findByText("HYSA"));
    fireEvent.change(within(dialog).getByLabelText("How account 1 counts"), { target: { value: "share" } });
    fireEvent.change(within(dialog).getByLabelText("Percent of account 1"), { target: { value: "25" } });
    await user.click(within(dialog).getByRole("button", { name: "Create goal" }));

    await waitFor(() => {
      expect(apiMock.post).toHaveBeenCalledWith("/planning/goals", {
        name: "Vacation",
        target_amount: 5000,
        target_date: null,
        accounts: [{ account_id: "a1", allocation: "share", fixed_amount: null, share_percent: 25 }],
      });
    });
  });

  it("deletes a goal after confirming", async () => {
    const user = userEvent.setup();
    renderApp({ initialPath: "/planning#section=goals", initialToken: "tok" });

    await user.click(await screen.findByRole("button", { name: "Delete Emergency fund" }));
    const confirm = await screen.findByRole("alertdialog");
    expect(within(confirm).getByText('Delete "Emergency fund"?')).toBeInTheDocument();
    await user.click(within(confirm).getByRole("button", { name: "Delete" }));

    await waitFor(() => expect(apiMock.delete).toHaveBeenCalledWith("/planning/goals/g1"));
  });
});
