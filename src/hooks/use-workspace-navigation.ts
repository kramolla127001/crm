import {useQuery} from "@tanstack/react-query";
import {BarChart3,FolderKanban,HardDrive,Package,Settings2} from "lucide-react";
import {useAuth,useMe} from "@/hooks/use-auth";
import {useSystemSettings} from "@/hooks/use-system-settings";
import {getModuleAvailability} from "@/lib/api/canonical-analytics";
import {listActiveBoards} from "@/lib/api/canonical-boards";
import {requestAccessRefresh} from "@/lib/request-access-refresh";
import {settingsSections} from "@/lib/settings-navigation";
import {hasPermission,canViewStylistStorage,canViewAnalytics,isSystemOwner} from "@/lib/permissions";

/** Navigation is a presentation hint, not an authorization grant. */
export function useWorkspaceNavigation(){
 const me=useMe(),settings=useSystemSettings(),owner=isSystemOwner(me);
 const {refetchProfile}=useAuth();
 const analytics=canViewAnalytics(me);
 const boards=useQuery({queryKey:["canonical-active-board-list",me.id],queryFn:()=>listActiveBoards(),
  ...requestAccessRefresh,enabled:me.active&&!owner});
 const availability=useQuery({queryKey:["crm-module-availability",me.id],queryFn:getModuleAvailability,
  ...requestAccessRefresh,enabled:analytics});
 const requestsAllowed=me.active&&(owner||(!boards.isError&&!!boards.data?.length));
 const items=[
  {to:"/requests",label:"Заявки",icon:FolderKanban,show:requestsAllowed},
  {to:"/products",label:"Товары",icon:Package,show:settings.navigation.catalog&&hasPermission(me,"catalog.view")},
  {to:"/storage",label:"Хранилище",icon:HardDrive,show:settings.navigation.storage&&canViewStylistStorage(me)},
  {to:"/canonical-analytics",label:"Аналитика",icon:BarChart3,show:analytics&&!availability.isError&&availability.data?.canonical_analytics===true},
 ] as const;
 const administration={to:"/settings",label:"Настройки",icon:Settings2,show:settingsSections(me).length>0} as const;
 const pending=(!owner&&boards.isPending)||(analytics&&availability.isPending);
 const failed=(!owner&&boards.isError)||(analytics&&availability.isError);
 return {items,administration,requestsAllowed,pending,failed,refresh:async()=>{await Promise.all([refetchProfile(),...(owner?[]:[boards.refetch()]),...(analytics?[availability.refetch()]:[])]);}};
}
