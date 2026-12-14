import { describe, it, expect, vi } from "vitest";
import { screen, fireEvent, within } from "@testing-library/react";
import { useLocation } from "react-router-dom";
import { renderWithRouter } from "@/test/queryClient";
import { HoldingsTable, type HoldingRow } from "./HoldingsTable";

let seq = 0;
function makeHolding(overrides: Partial<HoldingRow> = {}): HoldingRow {
  seq += 1;
  return {
    id: `h-${seq}`,
    security_id: `sec-${seq}`,
    ticker: "AAPL",
    name: "Apple Inc.",
    cusip: "037833100",
    label: null,
    quantity: 10,
    price: 150,
    market_value: 1500,
    cost_basis: 1000,
    unrealized_gl: 500,
    unrealized_gl_pct: 50,
    asset_class: "Equity",
    est_annual_income: 12,
    dividend_yield: 0.8,
    as_of_date: "2026-06-30",
    ...overrides,
  };
}

/** Body rows of the holdings table, as trimmed text. */
function bodyRowTexts(container: HTMLElement): string[] {
  return Array.from(container.querySelectorAll("tbody tr")).map((r) => r.textContent ?? "");
}

/** The strip's Display button (grouping, sort, columns). */
function optionsButton(): HTMLElement {
  return screen.getByRole("button", { name: "Display options" });
}

/** Opens the strip's Filter list and points at a field: its value picker. */
function pickField(name: string): HTMLElement {
  fireEvent.click(screen.getByRole("button", { name: "Filter" }));
  fireEvent.mouseEnter(screen.getByRole("menuitem", { name }));
  return screen.getByRole("dialog", { name });
}

/** A number filter: the operator, then the value, applied with Enter. */
function filterNumber(name: string, operator: ">" | "=" | "<", value: string) {
  const picker = pickField(name);
  fireEvent.click(within(picker).getByRole("radio", { name: operator }));
  const box = within(picker).getByRole("spinbutton", { name });
  fireEvent.change(box, { target: { value } });
  fireEvent.keyDown(box, { key: "Enter" });
}

function LocationProbe() {
  const loc = useLocation();
  return <div data-testid="loc">{loc.pathname}</div>;
}

describe("HoldingsTable — rendering", () => {
  it("renders ticker, name, quantity, values, and G/L cells", () => {
    renderWithRouter(
      <HoldingsTable
        holdings={[
          makeHolding({
            ticker: "AAPL", name: "Apple Inc.", quantity: 10.5, price: 150,
            market_value: 1575, cost_basis: 1000, unrealized_gl: 575, unrealized_gl_pct: 57.5,
          }),
        ]}
      />,
    );
    expect(screen.getByText("AAPL")).toBeInTheDocument();
    expect(screen.getByText("Apple Inc.")).toBeInTheDocument();
    expect(screen.getByText("10.5")).toBeInTheDocument();
    expect(screen.getByText("$150.00")).toBeInTheDocument();
    expect(screen.getByText("$1,575.00")).toBeInTheDocument();
    expect(screen.getByText("$1,000.00")).toBeInTheDocument();
    expect(screen.getByText("+$575.00")).toBeInTheDocument();
    expect(screen.getByText("+57.50%")).toBeInTheDocument();
  });

  it("colors gains green and losses red", () => {
    renderWithRouter(
      <HoldingsTable
        holdings={[
          makeHolding({ ticker: "UP", unrealized_gl: 500, unrealized_gl_pct: 50 }),
          makeHolding({ ticker: "DOWN", market_value: 800, unrealized_gl: -200, unrealized_gl_pct: -20 }),
        ]}
      />,
    );
    expect(screen.getByText("+$500.00").className).toContain("text-positive");
    expect(screen.getByText("-$200.00").className).toContain("text-negative");
    expect(screen.getByText("-20.00%").className).toContain("text-negative");
  });

  it("treats a zero G/L as a (green) gain with a plus sign", () => {
    renderWithRouter(
      <HoldingsTable holdings={[makeHolding({ unrealized_gl: 0, unrealized_gl_pct: 0 })]} />,
    );
    expect(screen.getByText("+$0.00").className).toContain("text-positive");
  });

  it("renders em-dashes for a missing ticker and cost basis", () => {
    const { container } = renderWithRouter(
      <HoldingsTable holdings={[makeHolding({ ticker: null, name: null, cost_basis: null })]} />,
    );
    const row = container.querySelector("tbody tr")!;
    expect(within(row as HTMLElement).getAllByText("—").length).toBeGreaterThanOrEqual(2);
  });

  it("shows the empty state when there are no holdings", () => {
    renderWithRouter(<HoldingsTable holdings={[]} />);
    expect(screen.getByText("No holdings found.")).toBeInTheDocument();
  });

  it("renders skeleton rows and no footer while loading", () => {
    const { container } = renderWithRouter(<HoldingsTable holdings={[]} isLoading />);
    expect(container.querySelectorAll("tbody[aria-busy] tr")).toHaveLength(6);
    expect(screen.queryByText("No holdings found.")).toBeNull();
    expect(screen.queryByText(/position/)).toBeNull();
  });

  it("counts the positions in the strip, singular vs plural", () => {
    const { unmount } = renderWithRouter(<HoldingsTable holdings={[makeHolding()]} />);
    expect(screen.getByText(/1 position$/)).toBeInTheDocument();
    unmount();
    renderWithRouter(<HoldingsTable holdings={[makeHolding(), makeHolding({ ticker: "MSFT" })]} />);
    expect(screen.getByText(/2 positions/)).toBeInTheDocument();
  });
});

describe("HoldingsTable — columns prop", () => {
  it("renders only the requested columns", () => {
    renderWithRouter(
      <HoldingsTable
        holdings={[makeHolding()]}
        columns={["ticker", "dividend_yield", "est_annual_income", "asset_class"]}
      />,
    );
    expect(screen.getByRole("columnheader", { name: "Ticker" })).toBeInTheDocument();
    expect(screen.getByRole("columnheader", { name: "Yield" })).toBeInTheDocument();
    expect(screen.getByRole("columnheader", { name: "Est. Annual Income" })).toBeInTheDocument();
    expect(screen.getByRole("columnheader", { name: "Asset Class" })).toBeInTheDocument();
    expect(screen.queryByRole("columnheader", { name: "Market Value" })).toBeNull();
    // Cell formatting for the optional columns
    expect(screen.getByText("0.80%")).toBeInTheDocument();
    expect(screen.getByText("$12.00")).toBeInTheDocument();
    expect(screen.getByText("Equity")).toBeInTheDocument();
  });

  it("renders em-dashes for null yield/income/asset class", () => {
    const { container } = renderWithRouter(
      <HoldingsTable
        holdings={[makeHolding({ est_annual_income: null, dividend_yield: null, asset_class: null })]}
        columns={["ticker", "dividend_yield", "est_annual_income", "asset_class"]}
      />,
    );
    const row = container.querySelector("tbody tr")!;
    expect(within(row as HTMLElement).getAllByText("—")).toHaveLength(3);
  });
});

describe("HoldingsTable — sorting", () => {
  const holdings = [
    makeHolding({ ticker: "AAPL", market_value: 1500 }),
    makeHolding({ ticker: "ZM", market_value: 3000 }),
    makeHolding({ ticker: "MSFT", market_value: 2000 }),
  ];

  it("sorts by market value descending by default", () => {
    const { container } = renderWithRouter(<HoldingsTable holdings={holdings} />);
    const rows = bodyRowTexts(container);
    expect(rows[0]).toContain("ZM");
    expect(rows[1]).toContain("MSFT");
    expect(rows[2]).toContain("AAPL");
  });

  it("clicking a header sorts by that column desc, then toggles asc", () => {
    const { container } = renderWithRouter(<HoldingsTable holdings={holdings} />);
    fireEvent.click(screen.getByRole("button", { name: "Ticker" }));
    expect(bodyRowTexts(container)[0]).toContain("ZM"); // desc: Z first
    fireEvent.click(screen.getByRole("button", { name: "Ticker" }));
    expect(bodyRowTexts(container)[0]).toContain("AAPL"); // asc: A first
  });
});

describe("HoldingsTable — row cap", () => {
  it("mounts the largest 100 positions until Show all is clicked", () => {
    const holdings = Array.from({ length: 101 }, (_, i) => makeHolding({ ticker: `T${i}`, market_value: 1000 - i }));
    const { container } = renderWithRouter(<HoldingsTable holdings={holdings} />);
    expect(bodyRowTexts(container)).toHaveLength(100);
    expect(screen.queryByText("T100")).toBeNull();
    fireEvent.click(screen.getByRole("button", { name: "Show all 101 positions (1 more)" }));
    expect(bodyRowTexts(container)).toHaveLength(101);
    expect(screen.getByText("T100")).toBeInTheDocument();
  });
});

describe("HoldingsTable — search", () => {
  it("filters by ticker or name and counts what is left", () => {
    const { container } = renderWithRouter(
      <HoldingsTable
        holdings={[
          makeHolding({ ticker: "AAPL", name: "Apple Inc." }),
          makeHolding({ ticker: "MSFT", name: "Microsoft Corp." }),
        ]}
      />,
    );
    fireEvent.click(screen.getByRole("button", { name: "Search" }));
    fireEvent.change(screen.getByPlaceholderText("Search ticker or name…"), {
      target: { value: "micro" },
    });
    expect(bodyRowTexts(container)).toHaveLength(1);
    expect(screen.getByText("MSFT")).toBeInTheDocument();
    expect(screen.queryByText("AAPL")).toBeNull();
    expect(screen.getByRole("status")).toHaveTextContent("1 position");
  });

  it("shows the no-match message when search excludes everything", () => {
    renderWithRouter(<HoldingsTable holdings={[makeHolding({ ticker: "AAPL" })]} />);
    fireEvent.click(screen.getByRole("button", { name: "Search" }));
    fireEvent.change(screen.getByPlaceholderText("Search ticker or name…"), {
      target: { value: "zzz" },
    });
    expect(screen.getByText("No holdings match the current filters.")).toBeInTheDocument();
  });
});

describe("HoldingsTable — options panel", () => {
  it("groups by asset class with per-group counts", () => {
    renderWithRouter(
      <HoldingsTable
        holdings={[
          makeHolding({ ticker: "AAPL", asset_class: "Equity" }),
          makeHolding({ ticker: "MSFT", asset_class: "Equity" }),
          makeHolding({ ticker: "BND", asset_class: "Bond" }),
          makeHolding({ ticker: "???", asset_class: null }),
        ]}
      />,
    );
    fireEvent.click(optionsButton());
    const groupSection = screen.getByText("Group by").parentElement!;
    fireEvent.click(within(groupSection).getByRole("radio", { name: "Asset Class" }));
    expect(screen.getByText("Bond")).toBeInTheDocument();
    expect(screen.getByText("Unknown")).toBeInTheDocument();
    expect(screen.getByText("(2)")).toBeInTheDocument(); // Equity group count
  });

  it("toggles a column off (but keeps clicking a missing one additive)", () => {
    renderWithRouter(<HoldingsTable holdings={[makeHolding()]} />);
    fireEvent.click(optionsButton());
    const columnsSection = screen.getByText("Columns").parentElement!;
    fireEvent.click(within(columnsSection).getByRole("button", { name: "Cost Basis" }));
    expect(screen.queryByRole("columnheader", { name: "Cost Basis" })).toBeNull();
    fireEvent.click(within(columnsSection).getByRole("button", { name: "Yield" }));
    expect(screen.getByRole("columnheader", { name: "Yield" })).toBeInTheDocument();
  });

  it("adds a numeric filter, shows it as a pill, and filters rows", () => {
    const { container } = renderWithRouter(
      <HoldingsTable
        holdings={[
          makeHolding({ ticker: "BIG", market_value: 3000 }),
          makeHolding({ ticker: "SMALL", market_value: 100 }),
        ]}
      />,
    );
    filterNumber("Market Value", ">", "1000");
    expect(bodyRowTexts(container)).toHaveLength(1);
    expect(screen.getByText("BIG")).toBeInTheDocument();
    expect(screen.getByRole("button", { name: "Filter: Market Value > 1000" })).toBeInTheDocument();
  });

  it("filters a figure on being empty or set", () => {
    const { container } = renderWithRouter(
      <HoldingsTable
        holdings={[
          makeHolding({ ticker: "NONE", unrealized_gl: null as never }),
          makeHolding({ ticker: "GAIN", unrealized_gl: 100 }),
        ]}
      />,
    );
    fireEvent.click(within(pickField("Unrealized G/L")).getByRole("button", { name: "is empty" }));
    expect(bodyRowTexts(container)).toHaveLength(1);
    expect(screen.getByText("NONE")).toBeInTheDocument();

    fireEvent.click(screen.getByRole("button", { name: "Filter: Unrealized G/L is empty" }));
    fireEvent.click(screen.getByRole("button", { name: "is set" }));
    expect(bodyRowTexts(container)).toHaveLength(1);
    expect(screen.getByText("GAIN")).toBeInTheDocument();
  });

  it("filters by asset class, or by having none", () => {
    const { container } = renderWithRouter(
      <HoldingsTable
        holdings={[
          makeHolding({ ticker: "AAPL", asset_class: "Equity" }),
          makeHolding({ ticker: "BND", asset_class: "Bond" }),
          makeHolding({ ticker: "???", asset_class: null }),
        ]}
      />,
    );
    fireEvent.click(within(pickField("Asset Class")).getByRole("button", { name: "Bond" }));
    expect(bodyRowTexts(container)).toHaveLength(1);
    expect(screen.getByText("BND")).toBeInTheDocument();

    fireEvent.click(screen.getByRole("button", { name: "Filter: Asset Class is Bond" }));
    fireEvent.click(screen.getByRole("button", { name: "None" }));
    expect(bodyRowTexts(container)).toHaveLength(1);
    expect(screen.getByText("???")).toBeInTheDocument();
  });

  it("removes a filter via its pill", () => {
    const { container } = renderWithRouter(
      <HoldingsTable holdings={[makeHolding({ market_value: 100 })]} />,
    );
    filterNumber("Market Value", ">", "1000");
    expect(screen.getByText("No holdings match the current filters.")).toBeInTheDocument();

    fireEvent.click(screen.getByRole("button", { name: "Remove filter Market Value" }));
    expect(bodyRowTexts(container)).toHaveLength(1);
  });
});

describe("HoldingsTable — refresh & navigation", () => {
  it("calls onRefresh when the refresh button is clicked", () => {
    const onRefresh = vi.fn();
    renderWithRouter(<HoldingsTable holdings={[makeHolding()]} onRefresh={onRefresh} />);
    fireEvent.click(screen.getByRole("button", { name: "Refresh holdings" }));
    expect(onRefresh).toHaveBeenCalledTimes(1);
  });

  it("disables the refresh button while refreshing", () => {
    renderWithRouter(
      <HoldingsTable holdings={[makeHolding()]} onRefresh={() => {}} isRefreshing />,
    );
    expect(screen.getByRole("button", { name: "Refresh holdings" })).toBeDisabled();
  });

  it("navigates to the holding page when a ticker is clicked", () => {
    renderWithRouter(
      <>
        <HoldingsTable holdings={[makeHolding({ ticker: "AAPL" })]} />
        <LocationProbe />
      </>,
    );
    fireEvent.click(screen.getByRole("button", { name: /AAPL/ }));
    expect(screen.getByTestId("loc")).toHaveTextContent("/holdings/AAPL");
  });
});

describe("HoldingsTable — holdings without a ticker showing", () => {
  it.each([
    ["a private fund, by its id", { ticker: null, name: "Private Fund LP", security_id: "sec-fund" }, "Private Fund LP", "/holdings/sec-fund"],
    ["a labelled holding, by its ticker", { ticker: "VMFXX", label: "Emergency fund" }, "Emergency fund", "/holdings/VMFXX"],
  ])("links %s", (_case, overrides, text, path) => {
    renderWithRouter(
      <>
        <HoldingsTable holdings={[makeHolding(overrides)]} />
        <LocationProbe />
      </>,
    );
    fireEvent.click(screen.getByRole("button", { name: text }));
    expect(screen.getByTestId("loc")).toHaveTextContent(path);
  });
});

describe("HoldingsTable — labels", () => {
  it("prefers the label, then the ticker, then the description", () => {
    const { container } = renderWithRouter(
      <HoldingsTable
        holdings={[
          makeHolding({ label: "Emergency fund", ticker: "VMFXX", name: "Vanguard Federal MMF", market_value: 3000 }),
          makeHolding({ label: null, ticker: "AAPL", name: "Apple Inc.", market_value: 2000 }),
          makeHolding({ label: null, ticker: null, name: "Untradeable Trust Unit", market_value: 1000 }),
        ]}
      />,
    );
    const rows = bodyRowTexts(container);
    expect(rows[0]).toContain("Emergency fund");
    expect(rows[0]).toContain("VMFXX"); // ticker demoted to the subtitle
    expect(rows[1]).toContain("AAPL");
    expect(rows[2]).toContain("Untradeable Trust Unit");
  });

  it("matches a search against the label", () => {
    const { container } = renderWithRouter(
      <HoldingsTable
        holdings={[
          makeHolding({ label: "Emergency fund", ticker: "VMFXX", name: "Vanguard Federal MMF" }),
          makeHolding({ ticker: "AAPL", name: "Apple Inc." }),
        ]}
      />,
    );
    fireEvent.click(screen.getByRole("button", { name: "Search" }));
    fireEvent.change(screen.getByPlaceholderText("Search ticker or name…"), {
      target: { value: "emergency" },
    });
    expect(bodyRowTexts(container)).toHaveLength(1);
    expect(screen.getByText("Emergency fund")).toBeInTheDocument();
  });
});

describe("HoldingsTable — detail drawer", () => {
  it("opens on row click showing CUSIP, description, and the label field", () => {
    const { container } = renderWithRouter(
      <HoldingsTable holdings={[makeHolding({ ticker: "AAPL", name: "Apple Inc.", cusip: "037833100" })]} />,
    );
    expect(screen.queryByLabelText("Label")).toBeNull();

    fireEvent.click(container.querySelector("tbody tr")!);

    expect(screen.getByText("Holding")).toBeInTheDocument();
    expect(screen.getByText("037833100")).toBeInTheDocument();
    expect(screen.getByLabelText("Label")).toHaveValue("");
    // Description appears both in the row subtitle and in the drawer
    expect(screen.getAllByText("Apple Inc.").length).toBeGreaterThan(1);
  });

  it("prefills the label field and closes on the close button", () => {
    const { container } = renderWithRouter(
      <HoldingsTable holdings={[makeHolding({ label: "Emergency fund" })]} />,
    );
    fireEvent.click(container.querySelector("tbody tr")!);
    expect(screen.getByLabelText("Label")).toHaveValue("Emergency fund");

    fireEvent.click(screen.getByRole("button", { name: "Close" }));
    expect(screen.queryByLabelText("Label")).toBeNull();
  });
});
