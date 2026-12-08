import { createFileRoute, Outlet, redirect, useRouterState } from "@tanstack/react-router";
import { Clock, LogOut, RefreshCw, UserX } from "lucide-react";
import { currentLocalSession } from "@/lib/local-client";
import { useAuth } from "@/hooks/use-auth";
import {SystemSettingsProvider,useSystemSettings} from "@/hooks/use-system-settings";
import { SidebarInset, SidebarProvider, SidebarTrigger } from "@/components/ui/sidebar";
import { AppSidebar } from "@/components/layout/app-sidebar";
import { AccountControls } from "@/components/layout/account-controls";
import { Button } from "@/components/ui/button";
import { LoadingState } from "@/components/common";
import { personName } from "@/lib/format";
import { canManageCategories, canManageEmployees } from "@/lib/permissions";
import { isKanbanPageScroll } from "@/lib/kanban-scroll-mode";
import { readTaskListView } from "@/lib/task-view-preference";

export const Route = createFileRoute("/_app")({
  ssr: false,
  beforeLoad: async () => {
    if (!currentLocalSession()) throw redirect({ to: "/login" });
  },
  component: AppLayout,
});

function AppLayout() {
  const { profile, profileLoading, profileError, refetchProfile, signOut, user } = useAuth();
  const pathname = useRouterState({ select: (state) => state.location.pathname });
  const adminTab = useRouterState({ select: (state) =>
    (state.location.search as { tab?: string })["tab"],
  });
  const taskViewSearch=useRouterState({select:state=>
    (state.location.search as {view?:string})["view"]});
  // The task list and Administration → Categories use the full-height workspace.
  // A request card opens as a modal over the list (/tasks/$taskId), so the list
  // keeps the same workspace layout underneath. Other admin tabs scroll normally.
  const isTaskList = /^\/tasks(\/[^/]+)?\/?$/.test(pathname);
  const isCategoryWorkspace = /^\/employees\/?$/.test(pathname)
    && (adminTab === "categories"
      || (!adminTab && !!profile &&
        canManageCategories(profile) && !canManageEmployees(profile)));
  // Page-scrolling Kanban must release the fixed-height app shell itself;
  // otherwise the outer page cannot grow beyond the viewport.
  const currentView=taskViewSearch==="kanban"||taskViewSearch==="table"
    ?taskViewSearch:readTaskListView(profile?.id??"none");
  const pageKanban=isKanbanPageScroll(isTaskList,currentView,profile?.kanban_scroll_mode);
  const isFixedWorkspace=(isTaskList&&!pageKanban)||isCategoryWorkspace||pathname==="/storage";

  if (profileLoading) return <div className="min-h-screen"><LoadingState label="Загружаем профиль…" /></div>;

  if (profileError || !profile)
    return (
      <Gate
        icon={<UserX className="size-6" />}
        title={profileError ? "Не удалось загрузить профиль" : "Профиль ещё не создан"}
        text={
          profileError?.message ??
          "Обычно профиль появляется сразу после регистрации. Обновите через несколько секунд или обратитесь к руководителю."
        }
        onRetry={refetchProfile}
        onSignOut={signOut}
      />
    );

  if (profile.role === "pending" || !profile.active)
    return (
      <Gate
        icon={<Clock className="size-6" />}
        title={profile.active ? "Ожидает назначения роли" : "Доступ отключён"}
        text={
          profile.active
            ? `${personName(profile)}, ваш аккаунт (${user?.login ?? ""}) создан. Руководитель производства назначит вам роль — после этого откроется рабочее пространство.`
            : "Ваш аккаунт деактивирован руководителем. Если это ошибка — свяжитесь с руководителем."
        }
        onRetry={refetchProfile}
        onSignOut={signOut}
      />
    );

  return (
    <SystemSettingsProvider key={profile.id} userId={profile.id}><SidebarProvider className={isFixedWorkspace ? "h-dvh overflow-hidden" : undefined}>
      <AppSidebar />
      <SidebarInset className={isFixedWorkspace ? "h-dvh min-h-0 min-w-0 overflow-hidden" : "min-w-0"}>
        <header className="sticky top-0 z-20 flex h-11 shrink-0 items-center gap-2 border-b bg-topbar px-3 backdrop-blur">
          <SidebarTrigger />
          <MobileAppName/>
          <AccountControls />
        </header>
        <main className={isFixedWorkspace
          ? "min-h-0 min-w-0 flex-1 overflow-hidden px-4 py-5 md:px-8 md:py-6"
          : "min-w-0 flex-1 px-4 py-5 md:px-8 md:py-6"
        }>
          <Outlet />
        </main>
      </SidebarInset>
    </SidebarProvider></SystemSettingsProvider>
  );
}

function MobileAppName(){
 const {app_name}=useSystemSettings();
 return <span className="min-w-0 truncate text-sm font-medium text-muted-foreground md:hidden">{app_name}</span>;
}
function Gate(props: {
  icon: React.ReactNode;
  title: string;
  text: string;
  onRetry: () => void;
  onSignOut: () => void;
}) {
  return (
    <div className="flex min-h-screen items-center justify-center p-6">
      <div className="w-full max-w-md rounded-xl border bg-card p-8 text-center shadow-sm">
        <div className="mx-auto mb-4 flex size-12 items-center justify-center rounded-full bg-accent text-accent-foreground">
          {props.icon}
        </div>
        <h1 className="text-lg font-semibold">{props.title}</h1>
        <p className="mt-2 text-sm text-muted-foreground">{props.text}</p>
        <div className="mt-6 flex justify-center gap-2">
          <Button variant="outline" onClick={props.onRetry}>
            <RefreshCw /> Проверить снова
          </Button>
          <Button variant="ghost" onClick={props.onSignOut}>
            <LogOut /> Выйти
          </Button>
        </div>
      </div>
    </div>
  );
}
