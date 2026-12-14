import { cn } from "@/lib/utils";

/**
 * The Fin logomark: the brushed fin, alone on the surface. Which drawing — the
 * one coloured for dark surfaces or for light — is the `--brand-mark` token's
 * to say (index.css), so this never branches on theme, and the sidebar of a
 * split theme gets the right one. The drawing leaves room around the fin for
 * its spatter; it is scaled up here so the fin itself fills the box.
 * Decorative: pair it with the "Fin" wordmark.
 */
export function FinMark({ className }: { className?: string }) {
  return (
    <span
      aria-hidden
      className={cn("block size-6 shrink-0 select-none bg-(image:--brand-mark) bg-size-[145%] bg-center bg-no-repeat", className)}
    />
  );
}
