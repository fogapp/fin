import type { ReactNode } from "react";
import { Hint } from "@/fog-ui/fog/hint";
import { cn } from "@/lib/utils";

interface ButtonProps extends React.ButtonHTMLAttributes<HTMLButtonElement> {
  variant?: "default" | "outline" | "ghost" | "destructive";
  size?: "xs" | "sm" | "md" | "lg" | "icon" | "icon-sm";
  /**
   * The hint an icon-size button shows on hover and focus: its aria-label by
   * default, so the icon is never the only thing a sighted person has to go
   * on. Shorter words when the label carries context the row already shows;
   * false for none. Text buttons show no hint.
   */
  tooltip?: ReactNode | false;
}

export function Button({ className, variant = "default", size = "md", tooltip, ...props }: ButtonProps) {
  const button = (
    <button
      className={cn(
        "inline-flex items-center justify-center gap-2 rounded-lg font-medium transition-colors focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-primary disabled:pointer-events-none disabled:opacity-50",
        {
          default: "bg-primary text-primary-foreground hover:bg-primary/90",
          outline: "border border-border bg-background hover:bg-accent",
          ghost: "hover:bg-accent hover:text-accent-foreground",
          destructive: "bg-destructive text-destructive-foreground hover:bg-destructive/90",
        }[variant],
        {
          xs: "h-7 px-2.5 text-xs",
          sm: "h-8 px-3 text-xs",
          md: "h-9 px-4 text-sm",
          lg: "h-10 px-6 text-sm",
          icon: "h-9 w-9",
          "icon-sm": "h-7 w-7",
        }[size],
        className,
      )}
      {...props}
    />
  );
  if (!size.startsWith("icon")) return button;
  return <Hint text={tooltip === undefined ? props["aria-label"] : tooltip}>{button}</Hint>;
}
