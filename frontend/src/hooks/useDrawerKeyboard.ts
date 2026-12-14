import { useEffect } from "react";

interface Options {
  onClose: () => void;
  onPrev?: () => void;
  onNext?: () => void;
  onFirst?: () => void;
  onLast?: () => void;
}

// Menus and popovers handle their own Escape and arrow keys; the drawer
// shouldn't close or move to another row underneath them.
const OWN_KEYS = '[role="menu"], [data-slot="popover-content"]';

/** Registers Escape / Arrow key handlers for a detail drawer panel. */
export function useDrawerKeyboard({ onClose, onPrev, onNext, onFirst, onLast }: Options) {
  useEffect(() => {
    function onKeyDown(e: KeyboardEvent) {
      // A key something on the page already used (a table walking its rows,
      // which moves the drawer along through its onRowFocus) isn't the
      // drawer's to act on a second time.
      if (e.defaultPrevented) return;
      if (e.target instanceof Element && e.target.closest(OWN_KEYS)) return;
      const tag = (e.target as HTMLElement)?.tagName;
      const isInput = tag === "INPUT" || tag === "TEXTAREA" || tag === "SELECT";
      if (e.key === "Escape" && !isInput) onClose();
      if (isInput) return;
      if (e.key === "ArrowUp")   { e.preventDefault(); if (e.metaKey || e.ctrlKey) onFirst?.(); else onPrev?.(); }
      if (e.key === "ArrowDown") { e.preventDefault(); if (e.metaKey || e.ctrlKey) onLast?.();  else onNext?.(); }
    }
    window.addEventListener("keydown", onKeyDown);
    return () => window.removeEventListener("keydown", onKeyDown);
  }, [onClose, onPrev, onNext, onFirst, onLast]);
}
