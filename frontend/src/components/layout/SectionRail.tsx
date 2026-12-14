import { ArrowUpRight } from "lucide-react";
import { Link } from "react-router-dom";
import { Tabs, TabsContent, TabsList, TabsTrigger } from "@/fog-ui/ui/tabs";
import { useIsMobile } from "@/fog-ui/hooks/use-mobile";
import { cn } from "@/lib/utils";

// ── Section rail ──────────────────────────────────────────────────────────────
// The shared section tabs of Cashflow, Investments and Settings: a labelled
// vertical rail on desktop (w-48, right border) that becomes a sideways-
// scrolling strip on a phone, and the active section's panel beside (or
// under) it. They are fog-ui's tabs (Radix): the rail is one Tab stop, the
// arrows switch section as they go (up/down on the rail, left/right on the
// strip), and the panel is labelled by its tab. Change it here, not per page.

export interface RailSection {
  id: string;
  label: string;
  /** Attention count rendered as a destructive pill after the label (e.g. open issues). */
  count?: number;
}

/** A row that goes to another page: a link under the tabs, not a tab. */
export interface RailLink {
  label: string;
  to: string;
}

const ITEM =
  "flex shrink-0 items-center gap-1.5 rounded-lg px-3 py-2 text-sm font-medium text-muted-foreground transition-colors hover:bg-accent hover:text-foreground focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-primary md:w-full md:justify-start md:text-left";

export function SectionRail({ title, sections, links, active, onSelect, panelClassName, children }: {
  /** Rail heading shown in the desktop `h-14` slot, and the tabs' name. */
  title: string;
  sections: RailSection[];
  /** Rows that open other pages, listed after the sections. */
  links?: RailLink[];
  active: string;
  onSelect: (id: string) => void;
  /** Classes for the panel, which fills the rest of the page. */
  panelClassName?: string;
  /** The active section. */
  children: React.ReactNode;
}) {
  const mobile = useIsMobile();
  return (
    <Tabs
      value={active}
      onValueChange={onSelect}
      orientation={mobile ? "horizontal" : "vertical"}
      className="h-full flex-col gap-0 md:flex-row"
    >
      <div className="flex w-full shrink-0 flex-row overflow-x-auto border-b bg-card md:w-48 md:flex-col md:border-b-0 md:border-r">
        <div className="hidden h-14 items-center border-b px-4 md:flex">
          <p className="text-sm font-medium">{title}</p>
        </div>
        <div className="flex flex-row p-1 md:flex-1 md:flex-col md:p-2">
          <TabsList
            variant="line"
            aria-label={title}
            className="h-auto! w-auto flex-row items-stretch justify-start gap-0 p-0 md:w-full md:flex-col"
          >
            {sections.map((s) => (
              <TabsTrigger
                key={s.id}
                value={s.id}
                className={cn(
                  ITEM,
                  "h-auto flex-none border-0 shadow-none after:hidden",
                  "data-[state=active]:bg-primary/8! data-[state=active]:text-primary! data-[state=active]:shadow-none!",
                )}
              >
                {s.label}
                {s.count != null && s.count > 0 && (
                  <span className="ml-auto rounded-full bg-destructive px-1.5 py-0.5 text-tiny font-medium leading-none text-destructive-foreground">
                    {s.count}
                  </span>
                )}
              </TabsTrigger>
            ))}
          </TabsList>
          {links && links.length > 0 && (
            <nav aria-label={`More in ${title}`} className="flex flex-row md:flex-col">
              {links.map((l) => (
                <Link key={l.to} to={l.to} className={ITEM}>
                  {l.label}
                  <ArrowUpRight size={13} className="ml-auto text-muted-foreground" />
                </Link>
              ))}
            </nav>
          )}
        </div>
      </div>

      <TabsContent value={active} className={cn("min-w-0", panelClassName)}>
        {children}
      </TabsContent>
    </Tabs>
  );
}
