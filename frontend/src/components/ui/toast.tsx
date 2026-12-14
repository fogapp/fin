import { toast as sonner } from "sonner";
import { Toaster as FogToaster } from "@/fog-ui/fog/toaster";
import { useChartTheme } from "@/components/charts/theme";

// ── Toast ─────────────────────────────────────────────────────────────────────
// App-wide transient notifications. Call `toast.success("Saved")` /
// `toast.error(...)` / `toast.info(...)` from anywhere (components, mutation
// callbacks, the global MutationCache handler). One <Toaster/> is mounted in
// App.tsx; do not hand-roll per-page toasts. Pass `{ action }` for a follow-up
// button (the Toaster sits outside the router, so actions take a callback, not a Link).
//
// fog-ui's toaster (sonner) draws and announces them; this keeps Fin's small
// vocabulary in front of it.

interface ToastAction {
  label: string;
  onClick: () => void;
}
interface ToastOptions {
  action?: ToastAction;
}

const TOAST_DURATION_MS = 4000;
/** Actionable toasts linger a little longer so there's time to reach the button. */
const ACTION_TOAST_DURATION_MS = 6000;

const settings = ({ action }: ToastOptions = {}) => ({
  action,
  duration: action ? ACTION_TOAST_DURATION_MS : TOAST_DURATION_MS,
});

export const toast = {
  success: (message: string, options?: ToastOptions) => void sonner.success(message, settings(options)),
  error: (message: string, options?: ToastOptions) => void sonner.error(message, settings(options)),
  info: (message: string, options?: ToastOptions) => void sonner.info(message, settings(options)),
};

// The theme lives on <html data-theme>; useChartTheme already watches it and
// sorts the themes into light and dark. Split themes have a dark sidebar but a
// light page, and toasts sit over the page, so they count as light.
export function Toaster() {
  const { mode } = useChartTheme();
  return <FogToaster theme={mode} position="bottom-right" closeButton />;
}
