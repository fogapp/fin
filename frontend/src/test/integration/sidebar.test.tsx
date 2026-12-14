import { describe, it, expect, beforeEach } from "vitest";
import { fireEvent, screen, within } from "@testing-library/react";
import { MemoryRouter } from "react-router-dom";
import { QueryClientProvider } from "@tanstack/react-query";
import { render } from "@testing-library/react";
import { Sidebar } from "@/components/layout/Sidebar";
import { SidebarProvider } from "@/fog-ui/ui/sidebar";
import { SearchPaletteContext } from "@/hooks/useSearchPalette";
import { AuthProvider } from "@/hooks/AuthProvider";
import { createAppQueryClient } from "@/lib/queryClient";

function renderSidebar({ path = "/", open = true, openSearch = () => {} } = {}) {
  return render(
    <QueryClientProvider client={createAppQueryClient()}>
      <MemoryRouter initialEntries={[path]}>
        <AuthProvider>
          <SearchPaletteContext.Provider value={{ openSearch }}>
            <SidebarProvider defaultOpen={open}>
              <Sidebar />
            </SidebarProvider>
          </SearchPaletteContext.Provider>
        </AuthProvider>
      </MemoryRouter>
    </QueryClientProvider>,
  );
}

describe("Sidebar", () => {
  beforeEach(() => localStorage.clear());

  it("lists the thirteen sections, with Settings in the dock rather than the list", () => {
    renderSidebar({ path: "/transactions/t1" });
    const sections = within(screen.getByRole("navigation", { name: "Sections" }));
    const links = sections.getAllByRole("link");
    expect(links.map((l) => l.textContent)).toEqual([
      "Dashboard", "Investments", "Cashflow", "Planning", "Market",
      "Transactions", "Merchants", "Categories", "Tags",
      "Accounts", "Loans", "Taxes", "Workflows",
    ]);
    expect(sections.queryByRole("link", { name: "Settings" })).toBeNull();
    expect(screen.getByRole("link", { name: "Settings" })).toHaveAttribute("href", "/settings");
  });

  it("lights the section the page is in, and the dashboard only at home", () => {
    renderSidebar({ path: "/transactions/t1" });
    expect(screen.getByRole("link", { name: "Transactions" })).toHaveAttribute("data-active", "true");
    expect(screen.getByRole("link", { name: "Dashboard" })).toHaveAttribute("data-active", "false");
  });

  it("opens search from the top of the list", () => {
    let opened = 0;
    renderSidebar({ openSearch: () => { opened += 1; } });
    fireEvent.click(screen.getByRole("button", { name: /Search/ }));
    expect(opened).toBe(1);
  });

  it("folds to icons, remembering it in fog-ui's cookie", () => {
    renderSidebar();
    fireEvent.click(screen.getByRole("button", { name: "Collapse sidebar" }));
    expect(document.querySelector('[data-slot="sidebar"]')).toHaveAttribute("data-state", "collapsed");
    expect(document.cookie).toContain("sidebar_state=false");
  });
});
