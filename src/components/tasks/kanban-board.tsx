import { useEffect, useRef, useState, type DragEvent, type PointerEvent } from "react";
import { Link } from "@tanstack/react-router";
import { useQueryClient } from "@tanstack/react-query";
import { CalendarDays, Flag, Lock, Rows3, UserRound, Zap } from "lucide-react";
import { toast } from "@/lib/toast";
import { readableTaskActionError, taskErrorMessage } from "@/lib/task-errors";
import { cn } from "@/lib/utils";
import { fmtDate, fmtDateTime, isOverdue, personName } from "@/lib/format";
import { needsMyAction } from "@/lib/permissions";
import { isMine } from "@/lib/filters";
import { normalizeKanbanScrollMode } from "@/lib/kanban-scroll-mode";
import { planWorkflowColumnTransition } from "@/lib/workflow-transitions";
import { workflowDropPayload } from "@/lib/workflow-drop-payload";
import { isReworkMode } from "@/lib/unified-review";
import { visibleKanbanColumnCards } from "@/lib/kanban-visibility";
import { archiveKanbanExecutor, taskKanbanExecutor, type KanbanExecutor } from "@/lib/kanban-executor";
import { COLUMN_STATUSES, WORKFLOW_COLUMN_DOT_COLORS, aggregateTaskStage, archivesForColumn, columnDropStatus, isArchiveColumn, tasksForWorkflowColumn, workflowColumn, workflowColumnTitleForRole, type WorkflowColumnId } from "@/lib/workflow-columns";
import { PhaseArchiveDialog } from "@/components/tasks/phase-archive-dialog";
import { ARCHIVE_PHASE_LABELS } from "@/lib/phase-archive-view";
import type { PhaseArchiveSummary } from "@/lib/api";
import { TaskCardMenu } from "@/components/tasks/task-card-menu";
import { permanentlyDeleteTask, qk, runTaskAction, setTaskFlag } from "@/lib/api";
import { evictDeletedTaskFromKanban } from "@/lib/task-deletion-cache";
import type { Category, Profile, Task, TaskAction, TaskStatus } from "@/lib/types";
import { DeadlineLabel, PriorityDot } from "@/components/common";
import { Tooltip, TooltipContent, TooltipProvider, TooltipTrigger } from "@/components/ui/tooltip";

export function KanbanBoard({
  tasks,
  columns,
  archives,
  me,
  profiles=[],
  onViewColumnAsTable,
  onRequestTransition,
}: {
  tasks: Task[];
  columns: readonly WorkflowColumnId[];
  archives: readonly PhaseArchiveSummary[];
  me: Profile;
  /** Names for display only; no permissions are inferred from this list. */
  profiles?: Profile[];
  onViewColumnAsTable: (status:TaskStatus)=>void;
  onRequestTransition: (task:Task,target:TaskStatus,action:TaskAction)=>void;
}) {
  const query = useQueryClient();
  const categoryNames=new Map((query.getQueryData<Category[]>(qk.categories)??[])
   .map(category=>[category.id,category.name]));
  const profileNames=new Map(profiles.map(profile=>[profile.id,personName(profile)]));
  const board = useRef<HTMLDivElement>(null);
  const pan = useRef<{ x: number; scrollLeft: number; dragged: boolean } | null>(null);
  const [deletingId, setDeletingId] = useState<string | null>(null);
  const [movingId, setMovingId] = useState<string | null>(null);
  const [confirmingDeleteId, setConfirmingDeleteId] = useState<string | null>(null);
  
  const [draggingId, setDraggingId] = useState<string | null>(null);
  const [dropTarget, setDropTarget] = useState<WorkflowColumnId | null>(null);
  const [openArchive, setOpenArchive] = useState<PhaseArchiveSummary | null>(null);
  // A colleague may delete a task while its Done snapshot is open. The
  // refreshed archive list is authoritative: close the now-orphaned modal.
  useEffect(()=>{
    if(openArchive && !archives.some(item=>item.run_id===openArchive.run_id))
      setOpenArchive(null);
  },[archives,openArchive]);
  const dialogOpen=confirmingDeleteId!==null||openArchive!==null;
  const planDrop=(task:Task,column:WorkflowColumnId)=>
    planWorkflowColumnTransition(task,column,me);
  const dragging = useRef<{id:string;status:TaskStatus}|null>(null);
  const pageScroll=normalizeKanbanScrollMode(me.kanban_scroll_mode)==="page";

  const startPan = (event: PointerEvent<HTMLDivElement>) => {
    if(dialogOpen){pan.current=null;return;}
    // React propagates events from portals through the component tree. The
    // delete confirmation and its backdrop are portals rendered outside the
    // board DOM; their pointer events must never start a Kanban pan.
    if (!event.currentTarget.contains(event.target as Node)) {
      pan.current = null;
      return;
    }
    if (event.pointerType !== "mouse" || event.button !== 0) return;
    if ((event.target as HTMLElement).closest("a,button,input,textarea")) return;
    pan.current = { x: event.clientX, scrollLeft: event.currentTarget.scrollLeft, dragged: false };
  };
  const movePan = (event: PointerEvent<HTMLDivElement>) => {
    if(dialogOpen){pan.current=null;return;}
    if (!event.currentTarget.contains(event.target as Node)) {
      pan.current = null;
      return;
    }
    if (!pan.current || !board.current) return;
    if ((event.buttons & 1) === 0) { pan.current = null; return; }
    const dx = event.clientX - pan.current.x;
    if (Math.abs(dx) > 5) pan.current.dragged = true;
    if (pan.current.dragged) {
      board.current.scrollLeft = pan.current.scrollLeft - dx;
      event.preventDefault();
    }
  };
  const endPan = () => { pan.current = null; };

  const clearDrag=()=>{
    dragging.current=null;
    setDraggingId(null);
    setDropTarget(null);
  };

  const onDeleteConfirmationChange=(taskId:string,open:boolean)=>{
    if(open){pan.current=null;clearDrag();}
    setConfirmingDeleteId(current=>open?taskId:current===taskId?null:current);
  };

  const startTaskDrag=(event:DragEvent<HTMLAnchorElement>,task:Task)=>{
    if(dialogOpen||movingId||deletingId||!columns.some(column=>planDrop(task,column)!==null)){
      event.preventDefault();return;
    }
    dragging.current={id:task.id,status:task.status};
    setDraggingId(task.id);
    setDropTarget(null);
    if(event.dataTransfer){
      event.dataTransfer.effectAllowed="move";
      event.dataTransfer.setData("text/plain",task.id);
    }
  };

  const draggedTask=()=>{
    const source=dragging.current;
    return source?tasks.find(task=>task.id===source.id&&task.status===source.status):undefined;
  };
  const allowDrop=(event:DragEvent<HTMLElement>,column:WorkflowColumnId)=>{
    const task=draggedTask();
    if(!task||dialogOpen||movingId||deletingId||!planDrop(task,column))return;
    event.preventDefault();
    if(event.dataTransfer)event.dataTransfer.dropEffect="move";
    setDropTarget(column);
  };
  const executeDrop=(task:Task,action:TaskAction,payload:Record<string,unknown>)=>{
    setMovingId(task.id);
    void (async()=>{
      try{
        const result=await runTaskAction(task.id,action,payload);
        if(result?.task){
          query.setQueryData<Task[]>(qk.tasks,previous=>
            previous?.map(row=>row.id===task.id?{...row,...result.task}:row));
          query.setQueryData(qk.task(task.id),result.task);
        }
        toast.success(taskErrorMessage(task.number,
          action==="route_styling"?"Передано в очередь стилистов":"Статус обновлён"));
      }catch(error){
        const readable=readableTaskActionError(error);
        toast.error(taskErrorMessage(task.number,readable.message));
      }finally{
        setMovingId(null);
        void query.invalidateQueries({queryKey:qk.tasks});
        void query.invalidateQueries({queryKey:qk.task(task.id)});
        void query.invalidateQueries({queryKey:qk.taskPart(task.id,"activity")});
        void query.invalidateQueries({queryKey:["phase_archives"]});
        void query.invalidateQueries({queryKey:["analytics"]});
      }
    })();
  };
  const dropTask=(event:DragEvent<HTMLElement>,column:WorkflowColumnId)=>{
    const task=draggedTask();
    const target=columnDropStatus(column);
    const plan=task?planDrop(task,column):null;
    if(!task||!target||!plan||dialogOpen||movingId||deletingId)return;
    event.preventDefault();
    clearDrag();
    // A summary is a first-stage handoff, not an automatic staff assignment.
    // Photo decisions and justified manual overrides still open the task form.
    // Never run a cancellation as an immediate DnD action. The task dialog
    // must collect the reason, regardless of status-override privileges.
    if(target==="cancelled"||!plan.immediate){
      onRequestTransition(task,target,plan.action);
      return;
    }
    const payload=workflowDropPayload(task,column,plan.action);
    executeDrop(task,plan.action,payload);
  };

  const updateFlag = async (task: Task, reason: string | null) => {
    const flagged = reason !== null;
    try {
      const result = await setTaskFlag(task.id, flagged, reason, task.version);
      if (result.task) {
        query.setQueryData<Task[]>(qk.tasks, previous =>
          previous?.map(item => item.id===task.id ? {...item, ...result.task} : item));
        query.setQueryData<Task | undefined>(qk.task(task.id), previous =>
          previous ? {...previous,...result.task} : previous);
      }
      toast.success(flagged ? "Заявка отмечена" : "Отметка снята");
    } finally {
      void query.invalidateQueries({queryKey:qk.tasks});
      void query.invalidateQueries({queryKey:qk.task(task.id)});
      void query.invalidateQueries({queryKey:qk.taskPart(task.id,"activity")});
    }
  };

  const deleteTask = async (task: Task) => {
    if (deletingId) return;
    setDeletingId(task.id);
    try {
      await permanentlyDeleteTask(task.id);
      // Also remove *every* cached personal Done snapshot. Invalidating the
      // task list alone leaves clickable orphaned archives until a refresh.
      await evictDeletedTaskFromKanban(query,task.id);
      toast.success(`Заявка №${task.number} удалена безвозвратно`);
    } catch (error) {
      toast.error(taskErrorMessage(task.number,
        error instanceof Error ? error.message : "Не удалось удалить заявку"));
      throw error;
    } finally {
      setDeletingId(null);
    }
  };

  return (
    <>
    <PhaseArchiveDialog archive={openArchive} onClose={()=>setOpenArchive(null)} profiles={profiles} me={me}/>
    <div
      ref={board}
      inert={dialogOpen}
      aria-disabled={dialogOpen}
      role="region"
      aria-label="Доска заявок. Перетащите карточку в доступную колонку для смены статуса. Пустую область можно тянуть для горизонтальной прокрутки."
      className={cn(
        "scrollbar-thin -mx-4 flex min-w-0 select-none gap-3 overflow-x-auto overscroll-x-contain px-4 pb-4 md:-mx-8 md:px-8",
        pageScroll
          ? "flex-none items-stretch overflow-y-visible"
          : "min-h-0 flex-1 overflow-y-hidden",
        dialogOpen&&"overflow-x-hidden overscroll-none touch-none",
      )}
      onPointerDown={startPan}
      onPointerMove={movePan}
      onPointerUp={endPan}
      onPointerLeave={endPan}
    >
      {columns.map((columnId) => {
        const meta=workflowColumn(columnId);
        const status:TaskStatus=COLUMN_STATUSES[columnId][0]??"completed";
        const archiveColumn=isArchiveColumn(columnId);
        const columnArchives=archivesForColumn(archives,columnId);
        const columnTitle=workflowColumnTitleForRole(columnId,me.role);
        const col = tasksForWorkflowColumn(tasks,columnId);
        const visibleCards = visibleKanbanColumnCards(col,status);
        const hasMore = visibleCards.length < col.length;
        const overdue = col.filter((t) => isOverdue(t)).length;
        const source=draggingId?tasks.find(task=>task.id===draggingId):undefined;
        const canReceive=!!source&&!!planDrop(source,columnId);
        // Shared aggregates contain only live work; finished snapshots remain in personal Done.
        const count=col.length+columnArchives.length;
        return (
          <section
            key={columnId}
            data-column={columnId}
            aria-label={`${meta.group}: ${columnTitle}`}
            className={cn(
              "flex min-w-[15rem] flex-1 basis-[clamp(16rem,27vw,26rem)] flex-col rounded-lg border border-transparent bg-column transition-colors",
              pageScroll?"h-auto min-h-[8rem]":"h-full min-h-0",
              canReceive&&"border-primary/40",
              canReceive&&dropTarget===columnId&&"border-primary bg-primary/10 ring-1 ring-primary/50",
            )}
            onDragOver={event=>allowDrop(event,columnId)}
            onDragEnter={event=>allowDrop(event,columnId)}
            onDragLeave={event=>{
              if(!event.currentTarget.contains(event.relatedTarget as Node))setDropTarget(previous=>previous===columnId?null:previous);
            }}
            onDrop={event=>dropTask(event,columnId)}
          >
            <header className="flex items-center gap-2 px-3 pb-2 pt-3">
              <span aria-hidden="true" data-testid="kanban-column-dot" className="size-2 shrink-0 rounded-full" style={{backgroundColor:WORKFLOW_COLUMN_DOT_COLORS[columnId]}} />
              <div className="min-w-0">
                <p className="truncate text-[10px] text-muted-foreground">{meta.group}</p>
                <h3 className="min-w-0 truncate text-xs font-semibold uppercase tracking-wide">{columnTitle}</h3>
              </div>
              <span className="text-xs text-muted-foreground tabular">{count}</span>
              {hasMore && (
                <button type="button"
                  aria-label={`Показать все ${col.length} заявок колонки «${columnTitle}» в таблице`}
                  title={`Все ${col.length} заявок в таблице`}
                  onClick={()=>onViewColumnAsTable(status)}
                  className="ml-auto inline-flex shrink-0 items-center gap-1 rounded-md border border-border bg-background px-2 py-1 text-[11px] font-medium text-foreground transition-colors hover:border-primary/50 hover:bg-accent focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring">
                  <Rows3 className="size-3.5" aria-hidden="true" />
                  В таблицу
                </button>
              )}
              {overdue > 0 && (
                <span className={cn(!hasMore&&"ml-auto","shrink-0 rounded bg-tone-danger/10 px-1.5 text-[11px] font-medium text-tone-danger")}>
                  {overdue} просроч.
                </span>
              )}
            </header>
            <div className={cn(
              "flex flex-col gap-2 px-2 pb-2",
              pageScroll?"overflow-visible":"min-h-0 flex-1 overflow-y-auto",
            )}>
              {columnArchives.map(archive=>{
                const executor=archiveKanbanExecutor(columnId,archive,profileNames);
                return (
                <button key={archive.run_id} type="button" draggable={false}
                  onClick={()=>{pan.current=null;clearDrag();setOpenArchive(archive);}}
                  aria-label={"Архив заявки №"+archive.number+": "+(archive.ld_article||"без артикула")+". Только просмотр"}
                  className="group block w-full flex-none cursor-pointer rounded-md border bg-card p-3 text-left text-sm shadow-xs transition-all hover:border-primary/60 hover:bg-accent/40 hover:shadow-sm focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring focus-visible:ring-offset-2">
                  <div className="flex items-center gap-2">
                    <PriorityDot priority={archive.priority==="High"||archive.priority==="Low"||archive.priority==="Medium"?archive.priority:"Medium"}/>
                    <span className="font-mono text-xs text-muted-foreground">№{archive.number}</span>
                    <Lock className="ml-auto size-3.5 text-muted-foreground/70" aria-hidden="true"/>
                  </div>
                  <p className="mt-2 truncate font-semibold" title={archive.ld_article??"Без артикула"}>
                    {archive.ld_article||"Без артикула"}
                  </p>
                  <p className="mt-0.5 truncate text-xs text-muted-foreground">
                    {categoryNames.get(archive.category_id)??"Без категории"}
                  </p>
                  <span className="mt-2 inline-flex w-fit items-center rounded-md border border-tone-success/25 bg-tone-success/10 px-2 py-1 text-[11px] font-medium text-tone-success">
                    {ARCHIVE_PHASE_LABELS[archive.phase]} · Готово
                  </span>
                  <div className="mt-2 flex min-w-0 items-center gap-1.5 text-xs text-muted-foreground">
                    <UserRound className="size-3.5 shrink-0" aria-hidden="true"/>
                    <span className="shrink-0">{executor.label}:</span>
                    <span className="truncate" title={executor.name}>{executor.name}</span>
                  </div>
                  <p className="mt-2 flex items-center gap-1.5 text-xs text-muted-foreground" title={"Дата завершения: "+fmtDateTime(archive.captured_at)}>
                    <CalendarDays className="size-3.5 shrink-0" aria-hidden="true"/>
                    <span>Завершена: {fmtDate(archive.captured_at)}</span>
                  </p>
                  <div className="mt-2.5 flex items-center justify-between gap-2 border-t pt-2 text-xs text-muted-foreground">
                    <span className="inline-flex items-center gap-1"><Lock className="size-3" aria-hidden="true"/>Только просмотр</span>
                    <span>Итерация {archive.iteration}</span>
                  </div>
                </button>
                );
              })}
              {count === 0 && (
                <p className="py-6 text-center text-xs text-muted-foreground">
                  Пусто
                </p>
              )}
              {visibleCards.map((task) => (
                <TaskCard
                  key={task.id}
                  task={task}
                  me={me}
                  executor={taskKanbanExecutor(columnId,task,profileNames)}
                  stageLabel={meta.kind==="aggregate"?aggregateTaskStage(task,columnId):null}
                  disabled={dialogOpen||deletingId !== null||movingId !== null}
                  deleting={deletingId === task.id}
                  draggable={!dialogOpen&&!movingId&&!deletingId&&columns.some(column=>planDrop(task,column)!==null)}
                  dragging={draggingId===task.id}
                  onDragStart={event=>startTaskDrag(event,task)}
                  onDragEnd={clearDrag}
                  onDelete={deleteTask}
                  onFlag={updateFlag}
                  onDeleteConfirmationChange={open=>onDeleteConfirmationChange(task.id,open)}
                />
              ))}
              {hasMore && (
                <p className="px-2 py-1 text-center text-xs text-muted-foreground">
                  Показано {visibleCards.length} из {col.length}
                </p>
              )}
            </div>
          </section>
        );
      })}
    </div>
    </>
  );
}

function TaskCard({
  task, me, executor, stageLabel, disabled, deleting, draggable, dragging, onDragStart, onDragEnd, onDelete, onFlag, onDeleteConfirmationChange,
}: {
  task: Task;
  me: Profile;
  executor: KanbanExecutor;
  stageLabel?: string|null;
  disabled: boolean;
  deleting: boolean;
  draggable: boolean;
  dragging: boolean;
  onDragStart:(event:DragEvent<HTMLAnchorElement>)=>void;
  onDragEnd:()=>void;
  onDelete: (task: Task) => Promise<void>;
  onFlag: (task: Task,reason: string | null) => Promise<void>;
  onDeleteConfirmationChange: (open:boolean) => void;
}) {
  const myTask = isMine(task, me.id);
  const myTurn = needsMyAction(task, me);
  return (
    <div className="relative w-full flex-none">
    <Link
      to="/tasks/$taskId"
      params={{ taskId: task.id }}
      search={(prev) => ({ ...prev, action: undefined })}
      resetScroll={false}
      draggable={draggable}
      onDragStart={onDragStart}
      onDragEnd={onDragEnd}
      aria-label={`Заявка №${task.number}: ${task.ld_article || "без артикула"}. Открыть карточку`}
      title={draggable?"Нажмите, чтобы открыть заявку, или перетащите в другую колонку":"Открыть заявку"}
      className={cn(
        "group block w-full flex-none cursor-pointer rounded-md border bg-card p-3 text-sm shadow-xs transition-all",
        draggable&&"cursor-grab active:cursor-grabbing",
        dragging&&"opacity-50",
        "hover:border-primary/60 hover:bg-accent/40 hover:shadow-sm",
        "focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring focus-visible:ring-offset-2",
        myTask && "border-l-2 border-l-primary",
        myTurn && "ring-1 ring-primary/40",
        disabled && "pointer-events-none opacity-60",
      )}
    >
      <div className="flex items-center gap-2">
        <PriorityDot priority={task.priority} />
        <span className="font-mono text-xs text-muted-foreground">№{task.number}</span>
        <span className="ml-auto" />
        {task.is_flagged && task.flag_reason && (
          <TooltipProvider delayDuration={200}>
            <Tooltip>
              <TooltipTrigger asChild>
                <span role="img"
                  aria-label={"Заявка отмечена: " + task.flag_reason}
                  title={task.flag_reason}
                  className="inline-flex size-5 shrink-0 cursor-help items-center justify-center text-tone-danger">
                  <Flag className="size-4 fill-rose-500/25" aria-hidden="true" />
                </span>
              </TooltipTrigger>
              <TooltipContent side="top" align="end"
                className="max-w-[19rem] whitespace-pre-wrap break-words">
                {task.flag_reason}
              </TooltipContent>
            </Tooltip>
          </TooltipProvider>
        )}
        <span className="w-7 shrink-0" aria-hidden="true" />
      </div>
      <p className="mt-2 truncate font-semibold" title={task.ld_article || "Без артикула"}>
        {task.ld_article || "Без артикула"}
      </p>
      <p className="mt-0.5 truncate text-xs text-muted-foreground" title={task.category?.name ?? undefined}>
        {task.category?.name ?? "Без категории"}
      </p>
      {stageLabel && (
        <span className="mt-2 inline-flex rounded-md border border-border px-2 py-1 text-[11px] text-muted-foreground">
          {stageLabel}
        </span>
      )}
      {(task.status==="review"||task.status==="design_review") && (
        <span className="mt-2 inline-flex w-fit items-center rounded-md border border-primary/35 bg-primary/10 px-2 py-1 text-[11px] font-semibold text-primary">
          На проверке
        </span>
      )}
      {isReworkMode(task.status) && (
        <span className="mt-2 inline-flex w-fit items-center rounded-md border border-tone-danger/35 bg-tone-danger/10 px-2 py-1 text-[11px] font-semibold text-tone-danger">
          На доработке
        </span>
      )}
      <div className="mt-2 flex min-w-0 items-center gap-1.5 text-xs text-muted-foreground">
        <UserRound className="size-3.5 shrink-0" aria-hidden="true"/>
        <span className="shrink-0">{executor.label}:</span>
        <span className="truncate" title={executor.name}>{executor.name}</span>
      </div>
      <p className="mt-2 flex items-center gap-1.5 text-xs text-muted-foreground" title={`Дата создания: ${fmtDateTime(task.created_at)}`}>
        <CalendarDays className="size-3.5 shrink-0" aria-hidden="true" />
        <span>Создана: {fmtDate(task.created_at)}</span>
      </p>
      <div className="mt-2.5 flex items-center justify-between gap-2 border-t pt-2 text-xs">
        <DeadlineLabel task={task} compact />
        {myTurn && (
          <span className="inline-flex items-center gap-1 whitespace-nowrap font-medium text-primary">
            <Zap className="size-3" aria-hidden="true" />
            Ваш ход
          </span>
        )}
      </div>
    </Link>
    <div className="absolute right-2 top-2 z-10">
      <TaskCardMenu task={task} me={me} disabled={disabled} deleting={deleting}
        onDelete={onDelete} onFlag={onFlag}
        onConfirmOpenChange={onDeleteConfirmationChange} />
    </div>
    </div>
  );
}
