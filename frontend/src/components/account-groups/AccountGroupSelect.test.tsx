import { describe, it, expect, vi, beforeEach } from "vitest";
import { useState } from "react";
import { screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { renderWithClient } from "@/test/queryClient";

vi.mock("@/api/client", () => ({ api: { get: vi.fn() } }));

import { api } from "@/api/client";
import { AccountGroupSelect } from "./AccountGroupSelect";

const apiMock = vi.mocked(api);

function Harness({ onChange }: { onChange: (id: string | null) => void }) {
  const [value, setValue] = useState<string | null>(null);
  return <AccountGroupSelect value={value} onChange={(id) => { setValue(id); onChange(id); }} />;
}

beforeEach(() => vi.resetAllMocks());

describe("AccountGroupSelect", () => {
  it("offers All accounts and each group, and reports the pick", async () => {
    apiMock.get.mockResolvedValue([
      { id: "g-ret", name: "Retirement", position: 0, account_ids: ["a"] },
      { id: "g-joint", name: "Joint", position: 1, account_ids: [] },
    ] as never);
    const onChange = vi.fn();
    const user = userEvent.setup();
    renderWithClient(<Harness onChange={onChange} />);

    const select = await screen.findByRole("combobox", { name: "Account group" });
    expect([...select.querySelectorAll("option")].map((o) => o.textContent)).toEqual(["All accounts", "Retirement", "Joint"]);

    await user.selectOptions(select, "Joint");
    expect(onChange).toHaveBeenLastCalledWith("g-joint");

    await user.selectOptions(select, "All accounts");
    expect(onChange).toHaveBeenLastCalledWith(null);
  });

  it("renders nothing while the household has no groups", async () => {
    apiMock.get.mockResolvedValue([] as never);
    renderWithClient(<Harness onChange={() => {}} />);

    await vi.waitFor(() => expect(apiMock.get).toHaveBeenCalledWith("/account_groups"));
    expect(screen.queryByRole("combobox", { name: "Account group" })).not.toBeInTheDocument();
  });
});
