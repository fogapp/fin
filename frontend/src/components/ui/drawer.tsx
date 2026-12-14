import { useRef } from "react";
import { X } from "lucide-react";
import { Dialog as RadixDialog } from "radix-ui";
import { Dialog, DialogClose, DialogOverlay, DialogPortal, DialogTitle } from "@/fog-ui/ui/dialog";
import { cn } from "@/lib/utils";
import { RememberOpener } from "./opener";

// ── Drawer ────────────────────────────────────────────────────────────────────
// Right-side sheet built on fog-ui's dialog (Radix: portal, focus trap, scroll lock,
// Escape/overlay dismiss, dialog semantics). For overlay-style drawers — the
// in-flow split-view panel in TransactionTable is a different pattern and
// intentionally not this component.
//
//   <Drawer open={open} onOpenChange={setOpen}>
//     <DrawerContent>
//       <DrawerHeader title="Add transaction" />
//       <div className="flex-1 overflow-y-auto p-4">…body…</div>
//       <DrawerFooter>…actions…</DrawerFooter>
//     </DrawerContent>
//   </Drawer>

export const Drawer = Dialog;

export function DrawerContent({ className, children, ...props }: React.ComponentPropsWithoutRef<typeof RadixDialog.Content>) {
  const openerRef = useRef<HTMLElement | null>(null);
  return (
    <DialogPortal>
      <DialogOverlay className="z-40 bg-black/40" />
      <RadixDialog.Content
        onCloseAutoFocus={(event) => {
          event.preventDefault();
          openerRef.current?.focus();
        }}
        aria-describedby={undefined}
        className={cn(
          "fixed inset-y-0 right-0 z-50 flex w-full flex-col border-l bg-card text-card-foreground shadow-xl focus:outline-none sm:w-96",
          className,
        )}
        {...props}
      >
        <RememberOpener intoRef={openerRef} />
        {children}
      </RadixDialog.Content>
    </DialogPortal>
  );
}

export function DrawerHeader({ title, className, children }: {
  title: string;
  className?: string;
  children?: React.ReactNode;
}) {
  return (
    <div className={cn("flex items-center justify-between border-b px-4 py-3", className)}>
      <DialogTitle asChild>
        <h2 className="text-sm font-medium">{title}</h2>
      </DialogTitle>
      {children}
      <DialogClose
        aria-label="Close"
        className="rounded-md p-1 text-muted-foreground transition-colors hover:bg-accent hover:text-foreground focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-primary"
      >
        <X size={16} />
      </DialogClose>
    </div>
  );
}

export function DrawerFooter({ className, ...props }: React.HTMLAttributes<HTMLDivElement>) {
  return <div className={cn("border-t p-4", className)} {...props} />;
}
