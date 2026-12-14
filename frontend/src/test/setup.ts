import "@testing-library/jest-dom";
import { configure } from "@testing-library/react";

// Pages are route-split (React.lazy), so a file's first render also compiles
// the page's module graph on demand. Under a fully parallel suite that can
// exceed the 1s default findBy* timeout; the wait is startup cost, not app
// slowness.
configure({ asyncUtilTimeout: 5000 });

// jsdom doesn't ship ResizeObserver; components that observe resizes need a stub.
if (typeof globalThis.ResizeObserver === "undefined") {
  globalThis.ResizeObserver = class {
    observe() {}
    unobserve() {}
    disconnect() {}
  } as never;
}

// jsdom doesn't implement scrollIntoView either.
if (typeof Element !== "undefined" && !Element.prototype.scrollIntoView) {
  Element.prototype.scrollIntoView = function () {};
}

// Nor pointer capture, which sonner takes when a toast is pressed (to swipe
// it away) — userEvent's clicks press it.
if (typeof Element !== "undefined" && !Element.prototype.setPointerCapture) {
  Element.prototype.setPointerCapture = function () {};
  Element.prototype.releasePointerCapture = function () {};
  Element.prototype.hasPointerCapture = function () { return false; };
}

// jsdom doesn't ship matchMedia; useIsMobile() etc. depend on it.
if (typeof window !== "undefined" && !window.matchMedia) {
  window.matchMedia = (query: string) => ({
    matches: false,
    media: query,
    onchange: null,
    addListener: () => {},
    removeListener: () => {},
    addEventListener: () => {},
    removeEventListener: () => {},
    dispatchEvent: () => false,
  } as MediaQueryList);
}

// sonner (fog-ui's toaster) keeps its toasts in a module-level store and
// replays the live ones to every new <Toaster />, so one test's toasts would
// reach the next.
import { afterEach } from "vitest";
import { toast } from "sonner";
afterEach(() => {
  toast.dismiss();
});
