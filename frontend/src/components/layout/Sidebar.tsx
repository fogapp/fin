import { startTransition } from "react";
import { NavLink, useLocation, useNavigate } from "react-router-dom";
import { useQuery } from "@tanstack/react-query";
import { LayoutDashboard, ArrowLeftRight, TrendingUp, BarChart2, Wallet, Store, Tags, Tag, Zap, Landmark, CreditCard, Receipt, Search, Target } from "lucide-react";
import { queries } from "@/api/queries";
import { useAuth } from "@/hooks/useAuth";
import { useSearchPalette } from "@/hooks/useSearchPalette";
import { FinMark } from "@/components/FinMark";
import { SidebarBrand, SidebarDock } from "@/fog-ui/fog/sidebar";
import {
  Sidebar as FogSidebar,
  SidebarContent,
  SidebarGroup,
  SidebarMenu,
  SidebarMenuButton,
  SidebarMenuItem,
  SidebarRail,
  useSidebar,
} from "@/fog-ui/ui/sidebar";
import { HouseholdMenuItems } from "./HouseholdSwitcher";
import { NotificationsPopover, NotificationsTrigger } from "./NotificationBell";

const NAV_GROUPS = [
  [
    { to: "/",           label: "Dashboard",   icon: LayoutDashboard, end: true },
    { to: "/investments",label: "Investments", icon: TrendingUp },
    { to: "/cashflow",   label: "Cashflow",    icon: Wallet },
    { to: "/planning",   label: "Planning",    icon: Target },
    { to: "/market",     label: "Market",      icon: BarChart2 },
  ],
  [
    { to: "/transactions", label: "Transactions", icon: ArrowLeftRight },
    { to: "/merchants",    label: "Merchants",    icon: Store },
    { to: "/categories",   label: "Categories",   icon: Tags },
    { to: "/tags",         label: "Tags",         icon: Tag },
  ],
  [
    { to: "/accounts", label: "Accounts", icon: Landmark },
    { to: "/loans",    label: "Loans",    icon: CreditCard },
    { to: "/taxes",    label: "Taxes",    icon: Receipt },
    { to: "/workflows", label: "Workflows", icon: Zap },
  ],
];

/** Rows are muted until hovered, and the current page wears Fin's tint, as Fin's sidebar always has. */
const ROW = "text-muted-foreground hover:text-foreground data-[active=true]:bg-primary/10 data-[active=true]:text-primary";

/**
 * Fin's sidebar, laid out to fog's standard (fog-ui SIDEBAR.md): Fin's mark
 * and name at the top, search and the sections, and a dock of the person's
 * menu (which switches household), the notifications bell and the settings
 * cog. It folds to icons (⌘B), and on a phone it is a sheet opened from the
 * bar across the top of the page.
 */
export function Sidebar() {
  const { pathname } = useLocation();
  const { logout } = useAuth();
  const { openSearch } = useSearchPalette();
  const { data: me } = useQuery(queries.me());
  const { data: notifications } = useQuery(queries.notifications());
  const { setOpenMobile } = useSidebar();
  // Following a link closes the phone's sheet; on a wider screen this is a no-op.
  const closeSheet = () => setOpenMobile(false);
  // Signing out on purpose goes home, not to a sign-in that would bring the
  // person back to the page they just left: one transition, so the signed-out
  // routes never see the page being left.
  const navigate = useNavigate();
  const signOut = () => startTransition(() => { navigate("/", { replace: true }); logout(); });

  return (
    <FogSidebar collapsible="icon">
      <SidebarBrand mark={<FinMark className="size-6" />} name="Fin" link={<NavLink to="/" onClick={closeSheet} />} />

      <SidebarContent className="gap-0">
        <nav aria-label="Sections" className="contents">
          <SidebarGroup className="pb-0">
            <SidebarMenu>
              <SidebarMenuItem>
                <SidebarMenuButton
                  tooltip="Search (⌘K)"
                  className={ROW}
                  onClick={() => {
                    closeSheet();
                    openSearch();
                  }}
                >
                  <Search aria-hidden />
                  <span>Search</span>
                  <kbd className="ml-auto text-tiny text-muted-foreground">⌘K</kbd>
                </SidebarMenuButton>
              </SidebarMenuItem>
            </SidebarMenu>
          </SidebarGroup>
          {NAV_GROUPS.map((group, gi) => (
            <SidebarGroup key={gi}>
              <SidebarMenu>
                {group.map(({ to, label, icon: Icon, end }) => (
                  <SidebarMenuItem key={to}>
                    <SidebarMenuButton
                      asChild
                      isActive={end ? pathname === to : pathname === to || pathname.startsWith(`${to}/`)}
                      tooltip={label}
                      className={ROW}
                    >
                      <NavLink to={to} end={end} onClick={closeSheet}>
                        <Icon aria-hidden />
                        <span>{label}</span>
                      </NavLink>
                    </SidebarMenuButton>
                  </SidebarMenuItem>
                ))}
              </SidebarMenu>
            </SidebarGroup>
          ))}
        </nav>
      </SidebarContent>

      <NotificationsPopover onNavigate={closeSheet}>
        <SidebarDock
          user={{
            name: me?.user?.name || me?.user?.email || "",
            detail: me?.user?.name ? me.user.email : undefined,
            image: me?.user?.avatar_url ?? undefined,
          }}
          menu={<HouseholdMenuItems onNavigate={closeSheet} />}
          onSignOut={signOut}
          notifications={{ link: <NotificationsTrigger />, unread: notifications?.unread_count ?? 0 }}
          settings={{ link: <NavLink to="/settings" onClick={closeSheet} />, active: pathname.startsWith("/settings") }}
        />
      </NotificationsPopover>
      <SidebarRail />
    </FogSidebar>
  );
}

