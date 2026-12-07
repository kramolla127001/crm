import { Link, useRouterState } from "@tanstack/react-router";
import { PanelsTopLeft, BarChart3, FolderKanban, HardDrive, Package, Settings2, Workflow } from "lucide-react";
import {
  Sidebar,
  SidebarContent,
  SidebarGroup,
  SidebarGroupContent,
  SidebarGroupLabel,
  SidebarHeader,
  SidebarMenu,
  SidebarMenuButton,
  SidebarMenuItem,
} from "@/components/ui/sidebar";
import { useMe } from "@/hooks/use-auth";
import { hasPermission, canAdministerCategories, canManageEmployees, canUnlockAccounts, canViewAnalytics, canViewStylistStorage } from "@/lib/permissions";

/** Primary navigation only; account actions are in the top-right header. */
export function AppSidebar() {
  const me = useMe();
  const pathname = useRouterState({ select: (state) => state.location.pathname });

  const items = [
    { to: "/tasks", label: "Заявки", icon: FolderKanban, show: true },
    { to: "/requests", label: "Универсальные заявки", icon: FolderKanban, show: true },
    { to: "/canonical-boards", label: "Универсальные доски", icon: PanelsTopLeft, show: true },
    { to: "/products", label: "Товары", icon: Package, show: hasPermission(me, "catalog.view") },
    { to: "/storage", label: "Хранилище", icon: HardDrive, show: canViewStylistStorage(me) },
    { to: "/analytics", label: "Аналитика", icon: BarChart3, show: canViewAnalytics(me) },
    { to: "/processes", label: "Бизнес-процессы", icon: Workflow, show: me?.role === "superuser" },
    { to: "/roles", label: "Роли и разрешения", icon: Settings2, show: me?.role === "superuser" },
    { to: "/organization", label: "Организационная структура", icon: Settings2, show: me?.role === "superuser" },
    { to: "/boards", label: "Воронки и доски", icon: PanelsTopLeft, show: me?.role === "superuser" },
    { to: "/employees", label: "Администрирование", icon: Settings2, show: canManageEmployees(me) || canAdministerCategories(me) || canUnlockAccounts(me) },
  ] as const;

  return (
    <Sidebar collapsible="icon">
      <SidebarHeader>
        <div className="flex items-center gap-2 px-1 py-1.5">
          <span className="inline-flex size-8 shrink-0 items-center justify-center rounded-md bg-primary font-mono text-xs font-medium text-primary-foreground">
            CP
          </span>
          <div className="min-w-0 group-data-[collapsible=icon]:hidden">
            <p className="truncate text-sm font-semibold">Контент-продакшн</p>
            <p className="truncate text-xs text-muted-foreground">AI Content CRM</p>
          </div>
        </div>
      </SidebarHeader>
      <SidebarContent>
        <SidebarGroup>
          <SidebarGroupLabel>Работа</SidebarGroupLabel>
          <SidebarGroupContent>
            <SidebarMenu>
              {items.filter((item) => item.show).map((item) => (
                <SidebarMenuItem key={item.to}>
                  <SidebarMenuButton asChild isActive={pathname.startsWith(item.to)} tooltip={item.label}>
                    <Link to={item.to}>
                      <item.icon />
                      <span>{item.label}</span>
                    </Link>
                  </SidebarMenuButton>
                </SidebarMenuItem>
              ))}
            </SidebarMenu>
          </SidebarGroupContent>
        </SidebarGroup>
      </SidebarContent>
    </Sidebar>
  );
}
