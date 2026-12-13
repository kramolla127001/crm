import { Link, useRouterState } from "@tanstack/react-router";
import { BarChart3, FolderKanban, HardDrive, Package, Settings2 } from "lucide-react";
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
import {useQuery} from "@tanstack/react-query";
import {getModuleAvailability} from "@/lib/api/canonical-analytics";
import {useSystemSettings} from "@/hooks/use-system-settings";
import {settingsSections,settingsNavigationActive} from "@/lib/settings-navigation";
import {listActiveBoards} from "@/lib/api/canonical-boards";
import { hasPermission, canViewStylistStorage, canViewAnalytics, isSystemOwner } from "@/lib/permissions";

/** Primary navigation only; account actions are in the top-right header. */
export function AppSidebar() {
  const me = useMe();
  const settings=useSystemSettings();
  const availability=useQuery({queryKey:["crm-module-availability",me.id],queryFn:getModuleAvailability,retry:false,staleTime:0,gcTime:0});
  const boards=useQuery({queryKey:["canonical-active-board-list",me.id],queryFn:()=>listActiveBoards(),retry:false,staleTime:0,gcTime:0,refetchOnWindowFocus:true,enabled:me.active&&!isSystemOwner(me)});
  const pathname = useRouterState({ select: (state) => state.location.pathname });

  const items = [
    { to: "/requests", label: "Заявки", icon: FolderKanban, show: me.active&&(isSystemOwner(me)||(!boards.isError&&!!boards.data?.length)) },
    { to: "/products", label: "Товары", icon: Package, show: settings.navigation.catalog && hasPermission(me, "catalog.view") },
    { to: "/storage", label: "Хранилище", icon: HardDrive, show: settings.navigation.storage && canViewStylistStorage(me) },
    { to: "/canonical-analytics", label: "Аналитика", icon: BarChart3, show: canViewAnalytics(me)&&!availability.isError&&availability.data?.canonical_analytics===true },
  ] as const;

  return (
    <Sidebar collapsible="icon">
      <SidebarHeader>
        <div className="flex items-center gap-2 px-1 py-1.5">
          <span className="inline-flex size-8 shrink-0 items-center justify-center rounded-md bg-primary font-mono text-xs font-medium text-primary-foreground">
            CRM
          </span>
          <div className="min-w-0 group-data-[collapsible=icon]:hidden">
            <p className="truncate text-sm font-semibold">{settings.app_name}</p>
            <p className="truncate text-xs text-muted-foreground">Рабочее пространство</p>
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
        {settingsSections(me).length>0&&<SidebarGroup>
          <SidebarGroupLabel>Управление</SidebarGroupLabel>
          <SidebarGroupContent>
            <SidebarMenu>
              <SidebarMenuItem>
                <SidebarMenuButton asChild isActive={settingsNavigationActive(pathname)} tooltip="Настройки">
                  <Link to="/settings"><Settings2/><span>Настройки</span></Link>
                </SidebarMenuButton>
              </SidebarMenuItem>
            </SidebarMenu>
          </SidebarGroupContent>
        </SidebarGroup>}
      </SidebarContent>
    </Sidebar>
  );
}
