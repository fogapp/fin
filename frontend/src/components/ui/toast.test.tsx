import { act, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { afterEach, describe, expect, it, vi } from "vitest";
import { Toaster, toast } from "./toast";

afterEach(() => {
  document.documentElement.removeAttribute("data-theme");
});

const toastOf = (text: string) => screen.getByText(text).closest("[data-sonner-toast]");

describe("toast", () => {
  it("shows nothing until something is said", () => {
    render(<Toaster />);
    expect(document.querySelector("[data-sonner-toast]")).toBeNull();
  });

  it("announces each kind in the notifications region", async () => {
    render(<Toaster />);

    act(() => {
      toast.success("Saved");
      toast.error("Could not save");
      toast.info("Syncing");
    });

    const saved = await screen.findByText("Saved");
    expect(saved.closest("[aria-live]")).toHaveAttribute("aria-live", "polite");
    expect(toastOf("Saved")).toHaveAttribute("data-type", "success");
    expect(toastOf("Could not save")).toHaveAttribute("data-type", "error");
    expect(toastOf("Syncing")).toHaveAttribute("data-type", "info");
  });

  it("runs its action and goes away", async () => {
    const view = vi.fn();
    render(<Toaster />);

    act(() => toast.success("Automation created", { action: { label: "View", onClick: view } }));
    await screen.findByText("Automation created");
    fireEvent.click(screen.getByRole("button", { name: "View" }));

    expect(view).toHaveBeenCalledTimes(1);
    await waitFor(() => expect(screen.queryByText("Automation created")).not.toBeInTheDocument());
  });

  it("can be closed", async () => {
    render(<Toaster />);

    act(() => toast.info("Syncing"));
    await screen.findByText("Syncing");
    fireEvent.click(screen.getByRole("button", { name: "Close toast" }));

    await waitFor(() => expect(screen.queryByText("Syncing")).not.toBeInTheDocument());
  });

  it("is dark on dark themes and light on split ones", async () => {
    document.documentElement.setAttribute("data-theme", "midnight");
    render(<Toaster />);
    act(() => toast.info("Syncing"));
    await screen.findByText("Syncing");
    const toaster = () => document.querySelector("[data-sonner-toaster]");
    expect(toaster()).toHaveAttribute("data-sonner-theme", "dark");

    act(() => document.documentElement.setAttribute("data-theme", "eclipse"));
    await waitFor(() => expect(toaster()).toHaveAttribute("data-sonner-theme", "light"));
  });
});
