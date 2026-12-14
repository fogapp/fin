import { describe, it, expect, vi } from "vitest";
import { useState } from "react";
import { screen, fireEvent, within } from "@testing-library/react";
import { renderWithClient } from "@/test/queryClient";
import type { Condition } from "@/fog-ui/fog/table-engine";
import { TableFilterBar } from "@/fog-ui/fog/table-filter-bar";
import { useCashFields } from "./transactionFilterFields";

// fog-ui's own tests cover the strip (picking a field, pills, all/any,
// search, Display). These cover Fin's pickers inside it.

vi.mock("@/api/client", () => ({
  api: {
    get: vi.fn((path: string) => {
      if (path === "/merchants") return Promise.resolve([{ id: "m1", name: "Safeway" }]);
      if (path === "/categories") {
        return Promise.resolve([
          { id: "c1", name: "Food", parent_id: null },
          { id: "c2", name: "Groceries", parent_id: "c1" },
        ]);
      }
      return Promise.resolve([]);
    }),
  },
}));

function Strip({ initial = [] }: { initial?: Condition[] }) {
  const [conditions, setConditions] = useState<Condition[]>(initial);
  const fields = useCashFields(conditions);
  return <TableFilterBar fields={fields} conditions={conditions} onConditionsChange={setConditions} />;
}

function pick(name: string): HTMLElement {
  fireEvent.click(screen.getByRole("button", { name: "Filter" }));
  fireEvent.mouseEnter(screen.getByRole("menuitem", { name }));
  return screen.getByRole("dialog", { name });
}

describe("the cash tables' filter fields", () => {
  it("offers No merchant, which filters for a blank merchant", () => {
    renderWithClient(<Strip />);
    fireEvent.click(within(pick("Merchant")).getByRole("button", { name: "No merchant" }));
    expect(screen.getByRole("button", { name: "Filter: Merchant is empty" })).toBeInTheDocument();
  });

  it("lists only top-level categories, and names the one chosen", async () => {
    renderWithClient(<Strip />);
    const picker = pick("Category");
    expect(await within(picker).findByRole("button", { name: "Food" })).toBeInTheDocument();
    expect(within(picker).queryByRole("button", { name: "Groceries" })).toBeNull();
    fireEvent.click(within(picker).getByRole("button", { name: "Food" }));
    expect(screen.getByText("Food")).toBeInTheDocument();
  });

  it("names a merchant pill by the merchant, on screen and to a screen reader", async () => {
    renderWithClient(<Strip initial={[{ id: 1, field: "merchant_id", operator: "equals", value: "m1" }]} />);
    expect(await screen.findByRole("button", { name: "Filter: Merchant is Safeway" })).toHaveTextContent("Safeway");
  });

  it("offers no None for a field that is never empty", () => {
    renderWithClient(<Strip />);
    const picker = pick("Source");
    expect(within(picker).getByRole("button", { name: "Bank" })).toBeInTheDocument();
    expect(within(picker).queryByRole("button", { name: "None" })).toBeNull();
  });

  it("reads an old filter on the merchant's name, but doesn't offer it for new ones", () => {
    renderWithClient(<Strip initial={[{ id: 1, field: "merchant_name", operator: "contains", value: "safe" }]} />);
    expect(screen.getByRole("button", { name: "Filter: Merchant name contains safe" })).toBeInTheDocument();
    fireEvent.click(screen.getByRole("button", { name: "Filter" }));
    expect(screen.queryByRole("menuitem", { name: "Merchant name" })).toBeNull();
  });
});
