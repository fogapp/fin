import { describe, it, expect, vi } from "vitest";
import { screen, fireEvent } from "@testing-library/react";
import { useState } from "react";
import { renderWithClient } from "@/test/queryClient";
import { ScopeFilter, type CashflowScopeState } from "./ScopeFilter";

vi.mock("@/api/client", () => ({
  api: {
    get: vi.fn((path: string) => {
      if (path === "/tags") {
        return Promise.resolve([
          { id: "t1", name: "Vacation", transaction_count: 4 },
          { id: "t2", name: "Reimbursed", transaction_count: 2 },
        ]);
      }
      return Promise.resolve([]);
    }),
  },
}));

function Harness({ onChange }: { onChange: (next: CashflowScopeState) => void }) {
  const [value, setValue] = useState<CashflowScopeState>({});
  return <ScopeFilter value={value} onChange={(next) => { setValue(next); onChange(next); }} />;
}

function openMenu() {
  fireEvent.pointerDown(screen.getByRole("button", { name: "Exclude tags" }), {
    button: 0, ctrlKey: false, pointerType: "mouse",
  });
}

describe("ScopeFilter — exclude tags", () => {
  it("ticks several tags without closing, then clears them", async () => {
    const onChange = vi.fn();
    renderWithClient(<Harness onChange={onChange} />);
    await screen.findByRole("button", { name: "Exclude tags" });

    openMenu();
    fireEvent.click(screen.getByRole("menuitemcheckbox", { name: "Vacation" }));
    fireEvent.click(screen.getByRole("menuitemcheckbox", { name: "Reimbursed" }));
    expect(onChange).toHaveBeenLastCalledWith({ excludeTagIds: ["t1", "t2"] });
    // Still open after ticking both, with both ticked.
    expect(screen.getByRole("menuitemcheckbox", { name: "Vacation" })).toHaveAttribute("aria-checked", "true");
    expect(screen.getByRole("menuitemcheckbox", { name: "Reimbursed" })).toHaveAttribute("aria-checked", "true");

    fireEvent.click(screen.getByRole("menuitem", { name: "Clear exclusions" }));
    expect(onChange).toHaveBeenLastCalledWith({ excludeTagIds: undefined });
    expect(screen.queryByRole("menu")).toBeNull();
  });
});
