import { createContext, useCallback, useContext, useRef, useState } from "react";
import { AlertDialog as RadixAlertDialog } from "radix-ui";
import {
  AlertDialog,
  AlertDialogDescription,
  AlertDialogOverlay,
  AlertDialogPortal,
  AlertDialogTitle,
} from "@/fog-ui/ui/alert-dialog";
import { DialogFooter } from "@/components/ui/dialog";
import { Button } from "@/components/ui/button";
import { RememberOpener } from "./opener";

// ── Confirm dialog ────────────────────────────────────────────────────────────
// Promise-based replacement for window.confirm, themed and keyboard-accessible,
// on fog-ui's alert dialog: it has to be answered, so a click on the dimmed
// page isn't one; Escape cancels.
//
//   const confirm = useConfirm();
//   if (await confirm({ title: `Delete "${name}"?`, destructive: true })) mutate();
//
// ConfirmProvider is mounted once in App.tsx.

export interface ConfirmOptions {
  title: string;
  description?: string;
  confirmLabel?: string;
  cancelLabel?: string;
  /** Styles the confirm button as destructive (delete/remove actions). */
  destructive?: boolean;
}

type ConfirmFn = (opts: ConfirmOptions) => Promise<boolean>;

const ConfirmContext = createContext<ConfirmFn | null>(null);

export function useConfirm(): ConfirmFn {
  const fn = useContext(ConfirmContext);
  if (!fn) throw new Error("useConfirm must be used within <ConfirmProvider>");
  return fn;
}

export function ConfirmProvider({ children }: { children: React.ReactNode }) {
  const [opts, setOpts] = useState<ConfirmOptions | null>(null);
  const resolver = useRef<(v: boolean) => void>(null);
  const openerRef = useRef<HTMLElement | null>(null);

  const confirm = useCallback<ConfirmFn>((options) => {
    return new Promise<boolean>((resolve) => {
      resolver.current?.(false);
      resolver.current = resolve;
      setOpts(options);
    });
  }, []);

  const settle = (value: boolean) => {
    resolver.current?.(value);
    resolver.current = null;
    setOpts(null);
  };

  return (
    <ConfirmContext.Provider value={confirm}>
      {children}
      <AlertDialog open={opts !== null} onOpenChange={(open) => { if (!open) settle(false); }}>
        {opts && (
          <AlertDialogPortal>
            <AlertDialogOverlay className="z-40 bg-black/40" />
            <RadixAlertDialog.Content
              {...(opts.description ? {} : { "aria-describedby": undefined })}
              onCloseAutoFocus={(event) => {
                event.preventDefault();
                openerRef.current?.focus();
              }}
              className="fixed left-1/2 top-1/2 z-50 max-h-[85vh] w-full max-w-sm -translate-x-1/2 -translate-y-1/2 overflow-y-auto rounded-xl border bg-card text-card-foreground shadow-xl focus:outline-none"
            >
              <RememberOpener intoRef={openerRef} />
              <div className="space-y-1 px-5 py-4">
                <AlertDialogTitle asChild>
                  <h2 className="font-semibold">{opts.title}</h2>
                </AlertDialogTitle>
                {opts.description && (
                  <AlertDialogDescription className="text-sm text-muted-foreground">{opts.description}</AlertDialogDescription>
                )}
              </div>
              <DialogFooter>
                <RadixAlertDialog.Cancel asChild>
                  <Button variant="outline" size="sm">
                    {opts.cancelLabel ?? "Cancel"}
                  </Button>
                </RadixAlertDialog.Cancel>
                <Button
                  variant={opts.destructive ? "destructive" : "default"}
                  size="sm"
                  autoFocus
                  onClick={() => settle(true)}
                >
                  {opts.confirmLabel ?? "Confirm"}
                </Button>
              </DialogFooter>
            </RadixAlertDialog.Content>
          </AlertDialogPortal>
        )}
      </AlertDialog>
    </ConfirmContext.Provider>
  );
}
