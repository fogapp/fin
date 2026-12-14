import { describe, it, expect, vi } from "vitest";
import { render, fireEvent } from "@testing-library/react";
import { useDrawerKeyboard } from "./useDrawerKeyboard";

function Harness({ onClose, onNext }: { onClose: () => void; onNext: () => void }) {
  useDrawerKeyboard({ onClose, onNext });
  return (
    <div>
      <button>page</button>
      <div role="menu"><div role="menuitem" tabIndex={-1}>item</div></div>
      <div data-slot="popover-content"><button>in popover</button></div>
    </div>
  );
}

describe("useDrawerKeyboard", () => {
  it("handles Escape and arrows from the page", () => {
    const onClose = vi.fn();
    const onNext = vi.fn();
    const { getByText } = render(<Harness onClose={onClose} onNext={onNext} />);
    fireEvent.keyDown(getByText("page"), { key: "ArrowDown" });
    fireEvent.keyDown(getByText("page"), { key: "Escape" });
    expect(onNext).toHaveBeenCalledTimes(1);
    expect(onClose).toHaveBeenCalledTimes(1);
  });

  it("leaves keys inside a menu or popover to them", () => {
    const onClose = vi.fn();
    const onNext = vi.fn();
    const { getByText } = render(<Harness onClose={onClose} onNext={onNext} />);
    for (const el of [getByText("item"), getByText("in popover")]) {
      fireEvent.keyDown(el, { key: "ArrowDown" });
      fireEvent.keyDown(el, { key: "Escape" });
    }
    expect(onNext).not.toHaveBeenCalled();
    expect(onClose).not.toHaveBeenCalled();
  });
});
