import { Fragment, useState, type ReactNode } from "react";
import { Check, ChevronDown, ChevronLeft, Pencil } from "lucide-react";
import { DeadlineLabel, PriorityBadge, PriorityIcon } from "@/components/common";
import { Badge, badgeVariants } from "@/components/ui/badge";
import { cn } from "@/lib/utils";
import { Select, SelectContent, SelectGroup, SelectLabel, SelectItem, SelectSeparator, SelectTrigger, SelectValue } from "@/components/ui/select";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Popover, PopoverContent, PopoverTrigger } from "@/components/ui/popover";
import { NONE } from "@/components/tasks/detail/command-dialog";
import { TaskDatePicker, type EditableTaskDate } from "@/components/tasks/detail/task-date-picker";
import { TaskArticleEditor } from "@/components/tasks/detail/task-article-editor";
import { TaskDescription } from "@/components/tasks/detail/task-description";
import { TaskProductUrl } from "@/components/tasks/detail/task-product-url";
import { fmtDateTime, personName } from "@/lib/format";
import { STATUS_TONES } from "@/lib/labels";
import { isReworkMode } from "@/lib/unified-review";
import { workflowColumn,workflowStageForTask,mainStatusForTask } from "@/lib/workflow-columns";
import { statusOptionsByMenuSection, taskStatusTagHeading } from "@/lib/task-status-menu-groups";
import type { Profile, Task, TaskAction } from "@/lib/types";
import type { SidebarSelect, TaskSidebarField } from "@/lib/task-detail-selects";

function Property({label,children,onEdit}:{label:string;children:ReactNode;onEdit?:(()=>void)|undefined}) {
 return <div className="grid grid-cols-[minmax(88px,0.9fr)_minmax(0,1.2fr)] items-start gap-x-3 gap-y-1 border-b border-border/50 py-3 last:border-b-0">
  <dt className="pt-1 text-xs font-medium leading-relaxed text-muted-foreground">{label}</dt>
  <dd className="flex min-w-0 items-start gap-1.5 text-sm">
   <div className="min-w-0 flex-1 break-words">{children}</div>
   {onEdit&&<button type="button" onClick={onEdit} title={`Изменить: ${label}`}
    aria-label={`Редактировать поле «${label}»`}
    className="flex size-7 shrink-0 items-center justify-center rounded-md text-muted-foreground hover:bg-accent hover:text-foreground focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring">
    <Pencil className="size-3.5" aria-hidden="true"/>
   </button>}
  </dd>
 </div>;
}

/** Exact Kanban stage as a compact, wrapping value.
 * Separating the department from the column title lets narrow sidebars show
 * the full status without covering the Radix selector's arrow or click area.
 */
function WorkflowStatusValue({task}:{task:Task}) {
 const column=workflowColumn(workflowStageForTask(task));
 const heading=taskStatusTagHeading(mainStatusForTask(task));
 const substatus=column.group==="Общее"?null:
  task.status==="review"||task.status==="design_review"?"На проверке"
   :isReworkMode(task.status)?"На доработке":column.title;
 return <span
  title={substatus?`${heading}: ${substatus}`:heading}
  className={cn(badgeVariants({variant:STATUS_TONES[task.status]}),
   "pointer-events-none flex w-full min-w-0 max-w-full flex-col items-start gap-0.5 whitespace-normal break-words px-2 py-1 text-left")}>
   <span className="block max-w-full text-[10px] font-normal leading-3">
     {heading}
   </span>
   {substatus&&<span className="block max-w-full break-words text-xs leading-4">
     {substatus}
   </span>}
  </span>;
}

/** The task details list shows employee names without avatar initials. */
function PersonValue({person}:{person?:Profile|null|undefined}) {
 return person
  ? <span className="block truncate" title={personName(person)}>{personName(person)}</span>
  : <span className="text-muted-foreground">—</span>;
}

function ChoiceProperty({
 label, field, selected, children, onSelect, saving, task,
}: {
 label: string; field: TaskSidebarField; selected?: SidebarSelect | undefined;
 task?: Task | undefined;
 children: ReactNode;
 onSelect?: ((field: TaskSidebarField, value: string) => void) | undefined;
 saving?: boolean | undefined;
}) {
 const interactive = !!(selected?.editable && selected.options.length && onSelect);
 const selfClaim = interactive && selected?.selfClaimOnly && selected.options.length === 1
  ? selected.options[0] : undefined;
 return <Property label={label}>
  {selfClaim ? (
   <div className="w-full space-y-1.5">
    {selected?.value&&<div className="truncate text-xs text-muted-foreground"
      title="Текущий назначенный стилист">{children}</div>}
    <Button type="button" variant="outline" size="sm" className="h-9 w-full"
     disabled={!!saving} onClick={() => onSelect?.(field, selfClaim.value)}>
     {"Назначить себя"}
    </Button>
   </div>
  ) : interactive ? (
   <Select value={selected.value || NONE} disabled={!!saving}
    onValueChange={value => { if(value !== NONE && value !== selected.value) onSelect?.(field, value); }}>
    <SelectTrigger aria-label={`Изменить: ${label}`}
     className={field==="status"
      ? "h-auto min-h-11 w-full min-w-0 gap-2 px-2 py-1 text-left text-sm [&>span]:min-w-0 [&>span]:flex-1 [&>span]:line-clamp-none [&>svg]:shrink-0"
      : "h-9 w-full min-w-0 gap-2 px-2 text-left text-sm [&>span]:min-w-0 [&>span]:flex-1 [&>svg]:shrink-0"}>
     <SelectValue><span className={field==="status"
      ? "block w-full min-w-0 whitespace-normal"
      : "block min-w-0 truncate"}>{children}</span></SelectValue>
    </SelectTrigger>
    <SelectContent className="max-h-[min(70vh,38rem)] max-w-[min(21rem,calc(100vw-1rem))] overflow-y-auto">
     {!selected.value && <SelectItem value={NONE} disabled>—</SelectItem>}
     {(field==="status"&&task
       ?statusOptionsByMenuSection(selected.options,task)
       :[{key:"default",heading:null,options:selected.options}]).map((group,index)=>
      <Fragment key={group.key}>
       {field==="status"&&index>0&&
        <SelectSeparator className="mx-1 my-1 h-px bg-border/70"/>}
       <SelectGroup>
        {group.heading&&<SelectLabel className="px-2 pb-1 pt-2 text-[11px] font-semibold text-muted-foreground">
         {group.heading}
        </SelectLabel>}
        {group.options.map(option=>
         <SelectItem key={option.value} value={option.value}
          disabled={option.disabled??false} title={option.disabledReason??option.label}>
          {field==="priority"
           ?<span className="inline-flex items-center gap-2">
             <PriorityIcon priority={option.value as Task["priority"]} decorative />
             {option.label}
            </span>
           :<span className="flex min-w-0 flex-col gap-0.5 whitespace-normal break-words">
             <span>{field==="status"?option.label.split(": ").at(-1):option.label}</span>
             {field==="status"&&option.disabled&&option.disabledReason&&
              <span className="text-[10px] leading-3 opacity-80">{option.disabledReason}</span>}
            </span>}
         </SelectItem>
        )}
       </SelectGroup>
      </Fragment>
     )}
    </SelectContent>
   </Select>
  ) : (
   // The field retains the same visual weight without implying an unauthorized choice.
   <div className="flex min-h-9 w-full items-center rounded-md border border-input bg-muted/10 px-2.5 text-sm text-foreground">
    {children}
   </div>
  )}
 </Property>;
}

/** A single compact control for the two independent, permission-gated manager slots. */
function ManagerSelector({
 primary, secondary, primarySelect, secondarySelect, onSelect, saving,
}: {
 primary?: Profile | null | undefined;
 secondary?: Profile | null | undefined;
 primarySelect?: SidebarSelect | undefined;
 secondarySelect?: SidebarSelect | undefined;
 onSelect?: ((field: TaskSidebarField, value: string) => void) | undefined;
 saving?: boolean | undefined;
}) {
 type ManagerSlot = "manager_id" | "secondary_manager_id";
 const [open, setOpen] = useState(false);
 const [editing, setEditing] = useState<ManagerSlot | null>(null);
 const [search, setSearch] = useState("");
 const canEditPrimary = !!(onSelect && primarySelect?.editable && primarySelect.options.length);
 const canEditSecondary = !!(onSelect && secondarySelect?.editable && secondarySelect.options.length);
 const canEdit = canEditPrimary || canEditSecondary;
 const primaryName = primary ? personName(primary) : "—";
 const secondaryName = secondary ? personName(secondary) : null;
 const changeOpen = (next: boolean) => {
  setOpen(next);
  if (!next) { setEditing(null); setSearch(""); }
 };
 const beginEdit = (field: ManagerSlot) => {
  setEditing(field);
  setSearch("");
 };
 const select = editing === "manager_id" ? primarySelect : secondarySelect;
 const options = (select?.options ?? []).filter(option =>
  option.label.toLocaleLowerCase("ru").includes(search.trim().toLocaleLowerCase("ru")) ||
  (option.value === "" && !search.trim())
 );
 const choose = (value: string) => {
  if (!editing || !onSelect || !select?.editable ||
      !select.options.some(option => option.value === value)) return;
  if (value !== select.value) onSelect(editing, value);
  changeOpen(false);
 };
 const selectedNames = (
  <span className="flex min-w-0 flex-1 flex-col gap-1.5">
   <span className="block truncate" title={primaryName}>{primaryName}</span>
   {secondaryName && <span className="block truncate" title={secondaryName}>{secondaryName}</span>}
  </span>
 );
 if (!canEdit) {
  return <div aria-label="Назначенные менеджеры"
   className="flex min-h-10 w-full min-w-0 items-center rounded-md border border-input bg-muted/10 px-3 py-2.5 text-sm">
   {selectedNames}
  </div>;
 }
 return <Popover open={open} onOpenChange={changeOpen}>
  <PopoverTrigger asChild>
   <button type="button" disabled={!!saving} aria-label="Изменить менеджеров"
    className="flex min-h-10 w-full min-w-0 items-center gap-2 rounded-md border border-input bg-background px-3 py-2.5 text-left text-sm transition-colors hover:bg-accent/40 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring disabled:cursor-wait disabled:opacity-60 data-[state=open]:border-ring">
    {selectedNames}
    <ChevronDown aria-hidden="true" className="size-4 shrink-0 text-muted-foreground"/>
   </button>
  </PopoverTrigger>
  <PopoverContent align="end" sideOffset={5}
   className="w-[min(21rem,calc(100vw-2rem))] space-y-2 p-2.5">
   {editing === null ? <>
    <p className="px-1 pb-1 text-xs font-semibold text-muted-foreground">Менеджеры заявки</p>
    {([
     {field:"manager_id" as const, label:"Основной менеджер",
      value:primaryName, editable:canEditPrimary},
     {field:"secondary_manager_id" as const, label:"Дополнительный менеджер",
      value:secondaryName ?? "Не назначен", editable:canEditSecondary},
    ]).map(item =>
     <button key={item.field} type="button"
      disabled={!item.editable || !!saving}
      aria-label={"Изменить: " + item.label}
      onClick={()=>beginEdit(item.field)}
      className="flex w-full min-w-0 items-center gap-2 rounded-md px-2.5 py-2 text-left transition-colors enabled:hover:bg-accent enabled:focus-visible:bg-accent focus-visible:outline-none disabled:cursor-default">
      <span className="min-w-0 flex-1">
       <span className="block text-[11px] font-medium text-muted-foreground">{item.label}</span>
       <span className="block truncate text-sm" title={item.value}>{item.value}</span>
      </span>
      {item.editable && <ChevronDown className="size-4 shrink-0 -rotate-90 text-muted-foreground" aria-hidden="true"/>}
     </button>
    )}
   </> : <>
    <div className="flex items-center gap-2">
     <button type="button" onClick={()=>setEditing(null)}
      aria-label="Назад к менеджерам"
      className="rounded-md p-1.5 hover:bg-accent focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring">
      <ChevronLeft className="size-4"/>
     </button>
     <span className="text-sm font-medium">
      {editing==="manager_id"?"Основной менеджер":"Дополнительный менеджер"}
     </span>
    </div>
    <Input aria-label="Поиск менеджера" value={search} autoComplete="off"
     onChange={event=>setSearch(event.target.value)}
     placeholder="Поиск сотрудника…" className="h-9"/>
    <div className="max-h-56 space-y-0.5 overflow-y-auto" aria-label="Выбор менеджера">
     {options.length ? options.map(option =>
      <button key={option.value || "remove"} type="button"
       aria-label={option.value ? "Выбрать: " + option.label : "Убрать второго менеджера"}
       disabled={!!saving}
       onClick={()=>choose(option.value)}
       className="flex w-full min-w-0 items-center gap-2 rounded-md px-2.5 py-2 text-left text-sm transition-colors hover:bg-accent focus-visible:outline-none focus-visible:bg-accent disabled:opacity-50">
       <span className="min-w-0 flex-1 truncate">{option.label}</span>
       {option.value===select?.value &&
        <Check aria-label="Назначен" className="size-4 shrink-0 text-primary"/>}
      </button>
     ) : <p className="px-2.5 py-3 text-xs text-muted-foreground">
      Сотрудники не найдены
     </p>}
    </div>
   </>}
  </PopoverContent>
 </Popover>;
}

export function TaskDetailsPanel({task,getEditor,selects,onSelect,onDateSave,onArticleSave,onProductUrlSave,onDescriptionSave,saving,archiveStageLabel}:{ 
 task:Task;
 getEditor:(action:TaskAction,label:string,field?:string)=>((()=>void)|undefined);
 selects?: Record<TaskSidebarField, SidebarSelect> | undefined;
 onSelect?: ((field:TaskSidebarField,value:string)=>void) | undefined;
 onDateSave?: ((field:EditableTaskDate,value:string|null,reason:string)=>Promise<void>) | undefined;
 onArticleSave?: ((value:string)=>Promise<void>) | undefined;
 onProductUrlSave?: ((value:string)=>Promise<void>) | undefined;
 onDescriptionSave?: ((value:string)=>Promise<void>) | undefined;
 saving?: boolean | undefined;
 /** Display the completed phase rather than the active task's later process status. */
 archiveStageLabel?: string | undefined;
}) {
 return <div className="space-y-1 px-4 pb-5 pt-4">
  <dl>
   <ChoiceProperty label="Статус" field="status" task={task} selected={selects?.status} onSelect={onSelect} saving={!!saving}>
    {archiveStageLabel
     ? <Badge variant="success" className="max-w-full whitespace-normal break-words">{archiveStageLabel}</Badge>
     : <WorkflowStatusValue task={task}/>}
   </ChoiceProperty>
   <Property label="Категория">{task.category?.name??"—"}</Property>
   <Property label="Артикул">
    <TaskArticleEditor key={task.id} value={task.ld_article} taskNumber={task.number}
     editable={!!onArticleSave && !!getEditor("update","Артикул","ld_article")}
     disabled={!!saving}
     onSave={async value=>{await onArticleSave?.(value);}}/>
   </Property>
   <Property label="Товар">
    <TaskProductUrl key={task.id} hideLabel value={task.product_url} taskNumber={task.number}
     editable={!!onProductUrlSave && !!getEditor("update","Ссылка на товар","product_url")}
     disabled={!!saving}
     onSave={async value=>{await onProductUrlSave?.(value);}}/>
   </Property>
   <ChoiceProperty label="Приоритет" field="priority" selected={selects?.priority} onSelect={onSelect} saving={!!saving}>
    <PriorityBadge priority={task.priority}/>
   </ChoiceProperty>
   <Property label="Менеджеры">
    <ManagerSelector primary={task.manager??task.initiator}
     secondary={task.secondary_manager}
     primarySelect={selects?.manager_id}
     secondarySelect={selects?.secondary_manager_id}
     onSelect={onSelect} saving={!!saving}/>
   </Property>
   <ChoiceProperty label="Креатор" field="creator_id" selected={selects?.creator_id} onSelect={onSelect} saving={!!saving}>
    <PersonValue person={task.creator}/>
   </ChoiceProperty>
   <ChoiceProperty label="Стилист" field="stylist_id" selected={selects?.stylist_id} onSelect={onSelect} saving={!!saving}>
    <PersonValue person={task.stylist}/>
   </ChoiceProperty>
   <ChoiceProperty label="Дизайнер" field="designer_id" selected={selects?.designer_id} onSelect={onSelect} saving={!!saving}>
    <PersonValue person={task.designer}/>
   </ChoiceProperty>
   <Property label="Дата создания">{fmtDateTime(task.created_at)}</Property>
   <Property label="Дата начала работы">
    <TaskDatePicker
     taskNumber={task.number}
     label="Дата начала работы"
     value={task.started_at}
     editable={!!onDateSave && !!getEditor("edit_dates","Дата начала работы","started_at")}
     saving={!!saving}
     onSave={async (value,reason)=>{await onDateSave?.("started_at",value,reason);}}
    >{fmtDateTime(task.started_at)}</TaskDatePicker>
   </Property>
   <Property label="Срок исполнения">
    <TaskDatePicker
     taskNumber={task.number}
     label="Срок исполнения"
     value={task.deadline_at}
     editable={!!onDateSave && !!getEditor("deadline","Срок исполнения","deadline_at")}
     saving={!!saving}
     requireReason
     onSave={async (value,reason)=>{await onDateSave?.("deadline_at",value,reason);}}
    >{archiveStageLabel?fmtDateTime(task.deadline_at):<DeadlineLabel task={task} hideIcon/>}</TaskDatePicker>
   </Property>
   <Property label="Дата завершения">
    <TaskDatePicker
     taskNumber={task.number}
     label="Дата завершения"
     value={task.completed_at}
     editable={!!onDateSave && !!getEditor("edit_dates","Дата завершения","completed_at")}
     saving={!!saving}
     onSave={async (value,reason)=>{await onDateSave?.("completed_at",value,reason);}}
    >{fmtDateTime(task.completed_at)}</TaskDatePicker>
   </Property>
  </dl>
  <section aria-labelledby="task-description-title" className="border-t border-border/50 pt-4">
   <TaskDescription key={task.id} value={task.description} taskNumber={task.number}
    editable={!!onDescriptionSave && !!getEditor("update","Описание","description")}
    disabled={!!saving}
    onSave={async value=>{await onDescriptionSave?.(value);}}/>
  </section>
 </div>;
}
