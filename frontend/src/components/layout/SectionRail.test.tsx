import { useState } from "react";
import { describe, expect, it } from "vitest";
import { fireEvent, render, screen, waitFor } from "@testing-library/react";
import { MemoryRouter } from "react-router-dom";
import { SectionRail } from "./SectionRail";

const SECTIONS = [
  { id: "one", label: "One" },
  { id: "two", label: "Two", count: 3 },
];

function Rail() {
  const [active, setActive] = useState("one");
  return (
    <MemoryRouter>
      <SectionRail title="Things" sections={SECTIONS} links={[{ label: "Elsewhere", to: "/elsewhere" }]} active={active} onSelect={setActive}>
        <p>{active} panel</p>
      </SectionRail>
    </MemoryRouter>
  );
}

describe("SectionRail", () => {
  it("is a tablist whose panel is labelled by the active tab", () => {
    render(<Rail />);
    const one = screen.getByRole("tab", { name: "One" });
    expect(screen.getByRole("tablist", { name: "Things" })).toBeInTheDocument();
    expect(one).toHaveAttribute("aria-selected", "true");
    expect(screen.getByRole("tabpanel", { name: "One" })).toHaveTextContent("one panel");
  });

  it("switches on press and with the arrows", async () => {
    render(<Rail />);
    fireEvent.mouseDown(screen.getByRole("tab", { name: /Two/ }), { button: 0, ctrlKey: false });
    expect(screen.getByRole("tabpanel")).toHaveTextContent("two panel");

    const two = screen.getByRole("tab", { name: /Two/ });
    two.focus();
    fireEvent.keyDown(two, { key: "ArrowUp" });
    await waitFor(() => expect(screen.getByRole("tabpanel")).toHaveTextContent("one panel"));
  });

  it("lists rows that open another page as links, not tabs", () => {
    render(<Rail />);
    const more = screen.getByRole("navigation", { name: "More in Things" });
    expect(more).toContainElement(screen.getByRole("link", { name: "Elsewhere" }));
    expect(screen.queryByRole("tab", { name: "Elsewhere" })).toBeNull();
  });
});
