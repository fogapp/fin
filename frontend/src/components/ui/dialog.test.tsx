import { useState } from "react";
import { act, fireEvent, render, screen } from "@testing-library/react";
import { describe, expect, it } from "vitest";
import { Dialog, DialogContent, DialogHeader } from "@/components/ui/dialog";
import { ConfirmProvider, useConfirm } from "@/components/ui/confirm";

const settle = () => act(() => new Promise((resolve) => setTimeout(resolve)));

describe("Dialog", () => {
  it("hands focus back to the button that opened it", async () => {
    function Opener() {
      const [open, setOpen] = useState(false);
      return (
        <>
          <button onClick={() => setOpen(true)}>Rename</button>
          <Dialog open={open} onOpenChange={setOpen}>
            <DialogContent>
              <DialogHeader title="Rename account" />
              <input aria-label="Name" />
            </DialogContent>
          </Dialog>
        </>
      );
    }
    render(<Opener />);
    const opener = screen.getByRole("button", { name: "Rename" });
    opener.focus();
    fireEvent.click(opener);
    expect(screen.getByRole("dialog", { name: "Rename account" })).toBeInTheDocument();
    fireEvent.click(screen.getByRole("button", { name: "Close" }));
    await settle();
    expect(document.activeElement).toBe(opener);
  });
});

describe("useConfirm", () => {
  it("asks in an alert dialog, and Cancel answers no and returns focus", async () => {
    let answer: boolean | undefined;
    function Asker() {
      const confirm = useConfirm();
      return <button onClick={async () => (answer = await confirm({ title: "Delete Checking?", destructive: true }))}>Delete</button>;
    }
    render(
      <ConfirmProvider>
        <Asker />
      </ConfirmProvider>,
    );
    const opener = screen.getByRole("button", { name: "Delete" });
    opener.focus();
    fireEvent.click(opener);
    expect(screen.getByRole("alertdialog", { name: "Delete Checking?" })).toBeInTheDocument();
    expect(document.activeElement).toBe(screen.getByRole("button", { name: "Confirm" }));
    fireEvent.click(screen.getByRole("button", { name: "Cancel" }));
    await settle();
    expect(answer).toBe(false);
    expect(document.activeElement).toBe(opener);
  });
});
