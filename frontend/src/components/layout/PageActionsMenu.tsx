import { Fragment } from "react";
import { Pencil } from "lucide-react";
import type { LucideIcon } from "lucide-react";
import {
  DropdownMenu,
  DropdownMenuTrigger,
  DropdownMenuContent,
  DropdownMenuItem,
  DropdownMenuSeparator,
} from "@/fog-ui/ui/dropdown-menu";
import { Hint } from "@/fog-ui/fog/hint";

export interface PageAction {
  label: string;
  icon?: LucideIcon;
  onSelect: () => void;
  disabled?: boolean;
  destructive?: boolean;
  /** Draws a separator above this item (group destructive actions at the end). */
  separatorBefore?: boolean;
}

/** The pencil menu in the page header: collects a page's action buttons into
 *  one dropdown so every header keeps the same [actions][bell][avatar] shape. */
export function PageActionsMenu({ actions }: { actions: PageAction[] }) {
  if (actions.length === 0) return null;

  return (
    <DropdownMenu>
      <Hint text="Page actions">
        <DropdownMenuTrigger asChild>
          <button
            aria-label="Page actions"
            className="flex h-8 w-8 items-center justify-center rounded-lg text-muted-foreground transition-colors hover:bg-accent hover:text-foreground focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-primary"
          >
            <Pencil size={15} />
          </button>
        </DropdownMenuTrigger>
      </Hint>
      <DropdownMenuContent align="end" className="min-w-44">
        {actions.map((action) => {
          const Icon = action.icon;
          return (
            <Fragment key={action.label}>
              {action.separatorBefore && <DropdownMenuSeparator />}
              <DropdownMenuItem
                disabled={action.disabled}
                variant={action.destructive ? "destructive" : "default"}
                onSelect={action.onSelect}
              >
                {Icon && <Icon />}
                {action.label}
              </DropdownMenuItem>
            </Fragment>
          );
        })}
      </DropdownMenuContent>
    </DropdownMenu>
  );
}
