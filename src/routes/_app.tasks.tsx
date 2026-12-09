import { archivesForColumn, columnsForRole, workflowColumn, visibleWorkflowColumns } from "@/lib/workflow-columns";
import { useEffect, useMemo, useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { createFileRoute, Outlet, useNavigate, redirect } from "@tanstack/react-router";
import { Columns3, Plus, Rows3 } from "lucide-react";
import { Button } from "@/components/ui/button";
import { ToggleGroup, ToggleGroupItem } from "@/components/ui/toggle-group";
import { EmptyState, ErrorState, LoadingState, PageHeader } from "@/components/common";
import { KanbanBoard } from "@/components/tasks/kanban-board";
import { TaskTable } from "@/components/tasks/task-table";
import { TaskFiltersBar } from "@/components/tasks/task-filters";
import { TaskQuickTags } from "@/components/tasks/task-quick-tags";
import { CreateTaskDialog } from "@/components/tasks/create-task-dialog";
import { useRealtimeInvalidate, useTasks } from "@/hooks/use-data";
import { useMe } from "@/hooks/use-auth";
import { applyFilters, isMine, type TaskFilters } from "@/lib/filters";
import { canCreateTask } from "@/lib/permissions";
import { applyQuickTaskFilters, quickFilterCounts } from "@/lib/task-quick-filters";
import { qk, fetchPhaseArchives } from "@/lib/api";
import { gateway } from "@/lib/local-client";
import { filterTasksByReadPermissions } from "@/lib/task-read-access";
import { stylistSharedReviewBoardTasks } from "@/lib/stylist-review-board";
import { MAIN_STATUSES, type AppRole, type TaskStatus, type MainStatus } from "@/lib/types";
import { isKanbanPageScroll } from "@/lib/kanban-scroll-mode";
import { cn } from "@/lib/utils";
import {
  readTaskListView, saveTaskListView, readTaskListScope, saveTaskListScope,
  readTaskListFilters, saveTaskListFilters, normalizeSavedTaskFilters,
  type TaskListView, type TaskListScope, type SavedTaskFilters,
} from "@/lib/task-view-preference";

interface TasksSearch extends Partial<Omit<TaskFilters, "scope">> {
  view?: TaskListView | undefined;
  scope?: TaskListScope | undefined;
}

const str = (v: unknown) => (typeof v === "string" && v ? v : undefined);

// Layout for the task list. The list stays mounted while a request opens in a
// modal at /tasks/$taskId, so view, scope, filters, sorting and scroll persist.
export const Route = createFileRoute("/_app/tasks")({
  beforeLoad: () => { throw redirect({ to: "/requests", replace: true }); },
  validateSearch: (s: Record<string, unknown>): TasksSearch => ({
    view: s["view"] === "table" || s["view"] === "kanban" ? s["view"] : undefined,
    scope: s["scope"] === "all" || s["scope"] === "mine" ? s["scope"] : undefined,
    number: str(s["number"]),
    ld: str(s["ld"]),
    category: str(s["category"]),
    status: (MAIN_STATUSES as readonly string[]).includes(String(s["status"])) ? (s["status"] as MainStatus) : undefined,
    initiator: str(s["initiator"]),
    executor: str(s["executor"]),
    priority: ["Low", "Medium", "High"].includes(String(s["priority"])) ? (s["priority"] as TaskFilters["priority"]) : undefined,
    deadline: ["overdue", "today", "week", "none"].includes(String(s["deadline"])) ? (s["deadline"] as TaskFilters["deadline"]) : undefined,
    showClosed: s["showClosed"] === true || s["showClosed"] === "true" ? true : undefined,
    quick: s["quick"] === "myTurn" || s["quick"] === "overdue" || s["quick"] === "both" ? s["quick"] : undefined,
  }),
  component: TasksPage,
});

function TasksPage() {
  const me = useMe();
  const search = Route.useSearch();
  const navigate = useNavigate({ from: "/tasks" });
  const [createOpen, setCreateOpen] = useState(false);
  const [preferredView, setPreferredView] = useState<TaskListView>(() => readTaskListView(me.id));
  const [preferredFilters, setPreferredFilters] = useState<SavedTaskFilters>(() => readTaskListFilters(me.id));
  const { tasks, isPending, error, refetch, profiles, categories } = useTasks();
  // A task deletion changes both the live list and all personal Done archives.
  // Refresh both on cross-tab/colleague broadcasts and reconnect.
  useRealtimeInvalidate("tasks-board", "tasks", [qk.tasks,["phase_archives"]]);

  // Every authorized column shows every assigned/unassigned task by default.
  // "Мои" remains a voluntary view filter, not a permission.
  const defaultScope: TaskListScope = "all";
  const [preferredScope, setPreferredScope] = useState<TaskListScope>(() => readTaskListScope(me.id) ?? defaultScope);
  const filters: TaskFilters = {
    scope: search.scope ?? preferredScope,
    number: search.number ?? preferredFilters.number,
    ld: search.ld ?? preferredFilters.ld,
    category: search.category ?? preferredFilters.category,
    status: search.status ?? preferredFilters.status,
    initiator: search.initiator ?? preferredFilters.initiator,
    executor: search.executor ?? preferredFilters.executor,
    priority: search.priority ?? preferredFilters.priority,
    deadline: search.deadline ?? preferredFilters.deadline,
    showClosed: search.showClosed ?? preferredFilters.showClosed,
    quick: search.quick ?? preferredFilters.quick,
  };
  const view = search.view ?? preferredView;
  const quick = filters.quick;
  const pageKanban = isKanbanPageScroll(true,view,me.kanban_scroll_mode);
  const rolesQuery = useQuery({
    queryKey: ["rbac", "roles"],
    queryFn: () => gateway<AppRole[]>("roles"),
    enabled: me.role !== "superuser",
    staleTime: 15_000,
    refetchInterval: 60_000,
  });
  const myRoleSettings = rolesQuery.data?.find((r) => r.slug === me.role);
  // Role-configured columns authorize visibility of all requests in them.
  // A missing or disabled role configuration must not expose any columns.
  const configuredColumns=useMemo(
    ()=>columnsForRole(me.role,myRoleSettings?.active?myRoleSettings.workflow_columns:[]),
    [me.role,myRoleSettings?.active,myRoleSettings?.workflow_columns],
  );
  const archiveQuery = useQuery({
    queryKey:["phase_archives",me.id],
    queryFn:fetchPhaseArchives,
    enabled:view==="kanban" && configuredColumns.some(id=>workflowColumn(id).kind==="archive"),
    staleTime:15_000,
    // Also catches changes made by colleagues while the board is open.
    refetchInterval:30_000,
  });
  const archives=archiveQuery.data??[];
  const filteredArchives = filters.scope==="mine" && !quick
    ? archives.filter(record=>
       record.assignee_id===me.id ||
       tasks.some(task=>task.id===record.task_id&&isMine(task,me.id))
      )
    : archives;
  // The database is the authority, but also hide data that may still exist in
  // the browser cache after a role is changed by another administrator.
  // The gateway and this cache guard apply task-read permissions. No role
  // retains a second, status-string based access list.
  const visibleTasks=useMemo(
   ()=>filterTasksByReadPermissions(tasks,me,configuredColumns),
   [tasks,me,configuredColumns],
  );

  // URL parameters win for shared links; otherwise restore the user\'s last choice.
  useEffect(() => {
    if (search.view) {
      setPreferredView(search.view);
      saveTaskListView(me.id, search.view);
    }
  }, [me.id, search.view]);

  // Explicit URL filters override the stored preference; otherwise restore the last choice.
  useEffect(() => {
    if (search.scope) {
      setPreferredScope(search.scope);
      saveTaskListScope(me.id, search.scope);
    }
  }, [me.id, search.scope]);

  const changeScope = (next: TaskListScope) => {
    setPreferredScope(next);
    saveTaskListScope(me.id, next);
    update({ scope: next, quick: undefined });
  };

  const changeView = (next: TaskListView) => {
    setPreferredView(next);
    saveTaskListView(me.id, next);
    update({ view: next });
  };

  // From an overflowing closed Kanban column, show all of its matching tasks
  // in the table. Keep existing search, scope and other filter preferences.
  const viewClosedColumnInTable = (status:TaskStatus) => {
    if(status!=="completed" && status!=="cancelled")return;
    setPreferredView("table");
    saveTaskListView(me.id,"table");
    update({view:"table",status,showClosed:true,quick:undefined});
  };

  // Persist every changed filter, including explicit clears, before navigating.
  // Switching layout or My/All never wipes the other filters.
  const update = (patch: Partial<TasksSearch>) => {
    const nextFilters = normalizeSavedTaskFilters({ ...filters, ...patch });
    setPreferredFilters(nextFilters);
    saveTaskListFilters(me.id, nextFilters);
    void navigate({ search: (prev: TasksSearch) => ({ ...prev, ...patch }), replace: true, resetScroll: false });
  };

  // When opening a filtered URL directly, preserve its explicit filters too.
  // Missing query parameters do not overwrite the user's previous selection.
  useEffect(() => {
    const fromUrl = normalizeSavedTaskFilters(search);
    if (!Object.keys(fromUrl).length) return;
    setPreferredFilters((current) => {
      const merged = normalizeSavedTaskFilters({ ...current, ...fromUrl });
      if (JSON.stringify(merged) === JSON.stringify(current)) return current;
      saveTaskListFilters(me.id, merged);
      return merged;
    });
  }, [me.id, search]);

  // Filter by one of the nine main statuses in both the table and Kanban.
  // Review/rework share a parent status by construction.
  const filtered = useMemo(() => {
    const sourceFilters=filters;
    // Keep the full filter bar useful with one or both quick tags. Only the
    // "Мои" restriction is bypassed so a tag includes every permitted task.
    if (quick) return applyQuickTaskFilters(visibleTasks,me,sourceFilters,quick);
    return applyFilters(visibleTasks,sourceFilters,me.id);
  }, [visibleTasks, JSON.stringify(filters), me]); // eslint-disable-line react-hooks/exhaustive-deps

  // The role-configured board is a projection, not a status enum. The same task
  // can appear in a manager's aggregate and a worker's current column.
  const columns = visibleWorkflowColumns(configuredColumns,filters.status,!!filters.showClosed);
  // The stylist's review/rework column is shared even under "Мои".
  // Table mode, other columns and explicit quick/search filters stay intact.
  const displayedTasks = view==="kanban"
   ? stylistSharedReviewBoardTasks(visibleTasks,filtered,me,columns,filters)
   : filtered;
  const archiveColumnsVisible=columns.some(id=>workflowColumn(id).kind==="archive");
  const hasVisibleArchive=archiveColumnsVisible &&
    columns.some(id=>archivesForColumn(filteredArchives,id).length>0);
  const counts = useMemo(() => quickFilterCounts(visibleTasks,me),[visibleTasks,me]);

  return (
    <div className={cn("flex min-w-0 flex-col gap-4",pageKanban?"min-h-full":"h-full min-h-0")}>
      <PageHeader
        title="Заявки"
        description={isPending ? "Загрузка…" : (
          <TaskQuickTags value={quick} myTurnCount={counts.myTurn}
            overdueCount={counts.overdue}
            onChange={(next)=>update({quick:next})}/>
        )}
        actions={
          <>
            <ToggleGroup type="single" size="sm" variant="outline" value={quick?"all":filters.scope} onValueChange={(v) => v && changeScope(v as TaskListScope)}>
              <ToggleGroupItem value="mine" className="px-3 text-xs">Мои</ToggleGroupItem>
              <ToggleGroupItem value="all" className="px-3 text-xs">Все</ToggleGroupItem>
            </ToggleGroup>
            <ToggleGroup type="single" size="sm" variant="outline" value={view} onValueChange={(v) => v && changeView(v as TaskListView)}>
              <ToggleGroupItem value="kanban" aria-label="Канбан" title="Канбан"><Columns3 /></ToggleGroupItem>
              <ToggleGroupItem value="table" aria-label="Таблица" title="Таблица"><Rows3 /></ToggleGroupItem>
            </ToggleGroup>
            {canCreateTask(me) && (
              <Button size="sm" onClick={() => setCreateOpen(true)}>
                <Plus /> Новая заявка
              </Button>
            )}
          </>
        }
      />
      <TaskFiltersBar
        filters={filters}
        onChange={update}
        categories={categories.list}
        profiles={profiles.list}
        showStatus
        statusOptions={MAIN_STATUSES}
      />

      {isPending ? (
        <LoadingState label="Загружаем заявки…" />
      ) : error ? (
        <ErrorState error={error} onRetry={() => refetch()} />
      ) : me.role !== "superuser" && rolesQuery.isPending ? (
        <LoadingState label="Проверяем доступные статусы заявок…" />
      ) : me.role !== "superuser" && rolesQuery.error ? (
        <ErrorState error={rolesQuery.error} onRetry={() => rolesQuery.refetch()} />
      ) : me.role !== "superuser" && !myRoleSettings ? (
        <ErrorState error={new Error("Не удалось определить ограничения доступа вашей роли")} onRetry={() => rolesQuery.refetch()} />
      ) : view==="kanban" && archiveQuery.isPending && archiveColumnsVisible ? (
        <LoadingState label="Загружаем завершённые этапы…" />
      ) : view==="kanban" && archiveQuery.error && archiveColumnsVisible ? (
        <ErrorState error={archiveQuery.error} onRetry={()=>archiveQuery.refetch()} />
      ) : tasks.length === 0 && !hasVisibleArchive ? (
        <EmptyState
          title="Нет доступных заявок"
          {...(canCreateTask(me)?{}:{description:"Если заявка должна быть доступна, проверьте права у администратора."})}
          action={canCreateTask(me) && <Button size="sm" onClick={() => setCreateOpen(true)}><Plus /> Новая заявка</Button>}
        />
      ) : displayedTasks.length === 0 && !hasVisibleArchive && view === "kanban" ? (
        <EmptyState title="Ничего не найдено" description="Измените фильтры или переключитесь на «Все»." />
      ) : view === "kanban" && columns.length === 0 ? (
        <EmptyState
          title="Нет отображаемых колонок"
          description="Проверьте фильтр статуса или включите «Закрытые»."
          action={<Button variant="outline" size="sm" onClick={() => update({ status: undefined, showClosed: true })}>Показать доступные этапы</Button>}
        />
      ) : view === "kanban" ? (
        <KanbanBoard tasks={displayedTasks} columns={columns} archives={filteredArchives} me={me} profiles={profiles.list}
          onViewColumnAsTable={viewClosedColumnInTable}
          onRequestTransition={(task,target,action)=>{
            void navigate({
              to:"/tasks/$taskId",params:{taskId:task.id},
              search:prev=>({...prev,action,status_target:target}),
              resetScroll:false,
            });
          }} />
      ) : (
        <TaskTable tasks={filtered} me={me} totalCount={visibleTasks.length}
          filterKey={JSON.stringify({userId:me.id,filters})} />
      )}
      <CreateTaskDialog open={createOpen} onOpenChange={setCreateOpen} />
      {/* The request card (/tasks/$taskId) renders here as a modal over the list. */}
      <Outlet />
    </div>
  );
}
