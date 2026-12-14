import { useState, type ComponentProps, type ReactNode } from "react";
import { useNavigate } from "react-router-dom";
import { useQuery, useMutation, useQueryClient } from "@tanstack/react-query";
import { formatDistanceToNow } from "date-fns";
import { queries } from "@/api/queries";
import { api } from "@/api/client";
import { cn } from "@/lib/utils";
import { Popover, PopoverContent, PopoverTrigger } from "@/fog-ui/ui/popover";
import type { AppNotification, NotificationSeverity } from "@/api/types";
import { invalidate, keys } from "@/api/keys";

// ── Notifications ─────────────────────────────────────────────────────────────
// Polls /notifications every minute; the dock's bell shows the unread count and
// the panel lists recent notifications with mark-read on click.

const SEVERITY_DOT: Record<NotificationSeverity, string> = {
  info: "bg-primary",
  warning: "bg-warning",
  error: "bg-negative",
  critical: "bg-negative",
};

/**
 * The notifications panel, opened from the bell in the sidebar's dock. It
 * wraps the dock so the bell (`NotificationsTrigger`, which the dock fills
 * in with its icon and badge) can open it from inside.
 */
export function NotificationsPopover({ children, onNavigate }: { children: ReactNode; onNavigate?: () => void }) {
  const qc = useQueryClient();
  const [open, setOpen] = useState(false);

  const { data } = useQuery(queries.notifications());
  const notifications = data?.notifications ?? [];
  const unreadCount = data?.unread_count ?? 0;

  const markRead = useMutation({
    mutationFn: (id: string) => api.post(`/notifications/${id}/read`, {}),
    onSuccess: () => invalidate(qc, keys.notifications),
  });

  const markAllRead = useMutation({
    mutationFn: () => api.post("/notifications/read_all", {}),
    onSuccess: () => invalidate(qc, keys.notifications),
  });

  return (
    <Popover open={open} onOpenChange={setOpen}>
      {children}
      <PopoverContent side="right" align="end" className="w-80 p-0" aria-label="Notifications">
        <div className="flex items-center justify-between border-b px-3 py-2">
          <p className="text-sm font-medium">Notifications</p>
          {unreadCount > 0 && (
            <button
              onClick={() => markAllRead.mutate()}
              className="text-xs text-muted-foreground hover:text-foreground transition-colors"
            >
              Mark all read
            </button>
          )}
        </div>

        <div className="max-h-96 overflow-y-auto">
          {notifications.length === 0 && (
            <p className="px-3 py-8 text-center text-xs text-muted-foreground">No notifications</p>
          )}
          {notifications.map((n) => (
            <NotificationItem
              key={n.id}
              notification={n}
              onRead={() => markRead.mutate(n.id)}
              onNavigate={() => {
                setOpen(false);
                onNavigate?.();
              }}
            />
          ))}
        </div>
      </PopoverContent>
    </Popover>
  );
}

/** The bell's button: the dock gives it its icon, badge and label. */
export function NotificationsTrigger(props: ComponentProps<"button">) {
  return (
    <PopoverTrigger asChild>
      <button type="button" {...props} />
    </PopoverTrigger>
  );
}

function NotificationItem({ notification: n, onRead, onNavigate }: {
  notification: AppNotification;
  onRead: () => void;
  onNavigate: () => void;
}) {
  const unread = n.read_at === null;
  const navigate = useNavigate();

  return (
    <button
      onClick={() => {
        if (unread) onRead();
        // A notification with a destination opens it (and closes the panel).
        if (n.href) {
          onNavigate();
          navigate(n.href);
        }
      }}
      className={cn(
        "flex w-full items-start gap-2.5 border-b px-3 py-2.5 text-left last:border-b-0 transition-colors",
        unread ? "bg-primary/5 hover:bg-primary/10" : "hover:bg-accent"
      )}
    >
      <span className={cn("mt-1.5 h-2 w-2 shrink-0 rounded-full", SEVERITY_DOT[n.severity] ?? SEVERITY_DOT.info, !unread && "opacity-30")} />
      <span className="min-w-0 flex-1">
        <span className={cn("block truncate text-sm", unread && "font-medium")}>{n.title}</span>
        {n.body && <span className="block truncate text-xs text-muted-foreground">{n.body}</span>}
        <span className="block text-caption text-muted-foreground">
          {formatDistanceToNow(new Date(n.created_at), { addSuffix: true })}
        </span>
      </span>
    </button>
  );
}
