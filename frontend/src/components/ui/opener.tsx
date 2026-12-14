import { useLayoutEffect, type RefObject } from "react";

/**
 * Remembers what had focus as a dialog opened — the button that opened it, as
 * a rule — so the dialog can hand focus back on close. Radix only does that
 * for its own Trigger, and fin's dialogs open from plain buttons and menu
 * items. A menu item is gone by the time the dialog closes; for one of those
 * it is the button that opened the menu.
 *
 * Render it first inside the dialog's content: its layout effect runs as the
 * content mounts, before an autoFocus field inside takes focus. The content's
 * onCloseAutoFocus then prevents Radix's own (which has no trigger to go to)
 * and focuses intoRef.current.
 */
export function RememberOpener({ intoRef }: { intoRef: RefObject<HTMLElement | null> }) {
  useLayoutEffect(() => {
    const active = document.activeElement;
    if (!(active instanceof HTMLElement)) return;
    const menu = active.closest<HTMLElement>("[role=menu][id]");
    intoRef.current = (menu && document.querySelector<HTMLElement>(`[aria-controls="${CSS.escape(menu.id)}"]`)) ?? active;
  }, [intoRef]);
  return null;
}
