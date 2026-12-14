import { describe, it, expect, vi, beforeEach } from "vitest";
import { screen, waitFor, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { renderWithClient } from "@/test/queryClient";

vi.mock("@/api/client", () => ({ api: { get: vi.fn(), post: vi.fn(), patch: vi.fn(), delete: vi.fn() } }));

import { api } from "@/api/client";
import { AccountGroupsDialog } from "./AccountGroupsDialog";

const apiMock = vi.mocked(api);

const ACCOUNTS = [
  { id: "a-ira", name: "Roth IRA", broker_name: "Fidelity", kind: "standard", hidden: false },
  { id: "a-401k", name: "401(k)", broker_name: "Vanguard", kind: "standard", hidden: false },
  { id: "a-ext", name: "Schwab", broker_name: null, kind: "external", hidden: false },
];

const GROUPS = [
  { id: "g-ret", name: "Retirement", position: 0, account_ids: ["a-ira"] },
  { id: "g-tax", name: "Taxable", position: 1, account_ids: [] },
];

beforeEach(() => {
  vi.resetAllMocks();
  apiMock.get.mockImplementation((path: string) => {
    if (path === "/account_groups") return Promise.resolve(GROUPS as never);
    if (path === "/accounts") return Promise.resolve(ACCOUNTS as never);
    return Promise.reject(new Error(`unexpected GET ${path}`));
  });
});

describe("AccountGroupsDialog", () => {
  it("opens on the first group with its accounts checked, leaving external accounts out", async () => {
    renderWithClient(<AccountGroupsDialog onClose={() => {}} />);

    expect(await screen.findByDisplayValue("Retirement")).toBeInTheDocument();
    await waitFor(() => expect(screen.getByRole("checkbox", { name: /Roth IRA/ })).toBeChecked());
    expect(screen.getByRole("checkbox", { name: /401\(k\)/ })).not.toBeChecked();
    expect(screen.queryByRole("checkbox", { name: /Schwab/ })).not.toBeInTheDocument();
  });

  it("saves a group's name and its whole membership", async () => {
    apiMock.patch.mockResolvedValue({ ...GROUPS[0], name: "Retirement accounts", account_ids: ["a-ira", "a-401k"] } as never);
    const user = userEvent.setup();
    renderWithClient(<AccountGroupsDialog onClose={() => {}} />);

    const name = await screen.findByDisplayValue("Retirement");
    await user.clear(name);
    await user.type(name, "Retirement accounts");
    await user.click(await screen.findByRole("checkbox", { name: /401\(k\)/ }));
    await user.click(screen.getByRole("button", { name: "Save group" }));

    await waitFor(() => expect(apiMock.patch).toHaveBeenCalledWith("/account_groups/g-ret", {
      name: "Retirement accounts",
      account_ids: ["a-ira", "a-401k"],
    }));
  });

  it("creates a new group", async () => {
    apiMock.post.mockResolvedValue({ id: "g-new", name: "Kids' 529s", position: 2, account_ids: [] } as never);
    const user = userEvent.setup();
    renderWithClient(<AccountGroupsDialog onClose={() => {}} />);

    await screen.findByDisplayValue("Retirement");
    await user.click(screen.getByRole("button", { name: /New group/ }));
    const name = screen.getByLabelText(/Name/);
    expect(name).toHaveValue("");
    await user.type(name, "Kids' 529s");
    await user.click(screen.getByRole("button", { name: "Create group" }));

    await waitFor(() => expect(apiMock.post).toHaveBeenCalledWith("/account_groups", { name: "Kids' 529s", account_ids: [] }));
  });

  it("reorders by sending every group's id in the new order", async () => {
    apiMock.patch.mockResolvedValue([GROUPS[1], GROUPS[0]] as never);
    const user = userEvent.setup();
    renderWithClient(<AccountGroupsDialog onClose={() => {}} />);

    await user.click(await screen.findByRole("button", { name: "Move Taxable up" }));

    await waitFor(() => expect(apiMock.patch).toHaveBeenCalledWith("/account_groups/reorder", { ids: ["g-tax", "g-ret"] }));
  });

  it("asks before deleting, and deletes only the group", async () => {
    apiMock.delete.mockResolvedValue(undefined as never);
    const user = userEvent.setup();
    renderWithClient(<AccountGroupsDialog onClose={() => {}} />);

    await screen.findByDisplayValue("Retirement");
    await user.click(screen.getByRole("button", { name: "Delete group" }));

    const confirm = await screen.findByRole("alertdialog");
    expect(within(confirm).getByText(/accounts and their history stay/)).toBeInTheDocument();
    expect(apiMock.delete).not.toHaveBeenCalled();
    await user.click(within(confirm).getByRole("button", { name: "Delete group" }));

    await waitFor(() => expect(apiMock.delete).toHaveBeenCalledWith("/account_groups/g-ret"));
  });
});
