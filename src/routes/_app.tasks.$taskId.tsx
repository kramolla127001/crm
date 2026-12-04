import { createFileRoute, useNavigate } from "@tanstack/react-router";
import { useEffect, useMemo, useRef, useState, type ReactNode } from "react";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { toast } from "@/lib/toast";
import { ChevronRight, Image as ImageIcon, Laptop, FolderOpen, PanelRightClose, PanelRightOpen, X } from "lucide-react";
import { useTask,useTaskAction } from "@/hooks/use-data";
import { useCloseTaskModalOnStatusAccessLoss } from "@/hooks/use-task-modal-status-access";
import { useSlots,useTaskActivity,useTaskHistory,useTaskLogs,useStageComments } from "@/hooks/use-task-detail";
import { useMe } from "@/hooks/use-auth";
import { qk,addStageComment,uploadCommentPhoto,cleanupCommentPhotos,selectAssetVersion,signedUrl,removeAsset,assignTaskManager,assignSecondaryTaskManager } from "@/lib/api";
import { gateway } from "@/lib/local-client";
import { availableActions,canSeeComments,uploadableKinds,hasPermission,canReplaceAsset,canRemoveAsset,canEditTaskField,canAssignTaskField,canEditTaskDate } from "@/lib/permissions";
import { STATUS_LABELS,ACTION_LABELS,ASSET_KIND_LABELS,REJECTION_REASONS,REVIEW_STATE_LABELS } from "@/lib/labels";
import { TASK_STATUSES } from "@/lib/types";
import { MANUAL_STATUS_OPTIONS } from "@/lib/manual-status-options";
import { fmtDateTime,toDatetimeLocal } from "@/lib/format";
import { DeadlineLabel,EmptyState,ErrorState,LoadingState,PersonChip,PriorityBadge,StatusBadge,ReviewTagDivider,ReworkTag } from "@/components/common";
import { Dialog,DialogClose,DialogContent,DialogHeader,DialogTitle } from "@/components/ui/dialog";
import { Button } from "@/components/ui/button";
import { AlertDialog,AlertDialogContent,AlertDialogHeader,AlertDialogTitle,AlertDialogDescription,AlertDialogFooter,AlertDialogCancel } from "@/components/ui/alert-dialog";
import { Input } from "@/components/ui/input";
import { CommandDialog,val,type Values,type Field } from "@/components/tasks/detail/command-dialog";
import { testingCompletionPayload } from "@/lib/testing-completion";
import { TaskDetailsPanel } from "@/components/tasks/detail/task-details-panel";
import type { EditableTaskDate } from "@/components/tasks/detail/task-date-picker";
import { TaskActivityFeed } from "@/components/tasks/detail/task-activity-feed";
import { TaskReworkReason } from "@/components/tasks/detail/task-rework-reason";
import { TaskCancellationReason } from "@/components/tasks/detail/task-cancellation-reason";
import { scrollToTaskModalElement } from "@/lib/task-stage-scroll";
import {taskStageFeedKey} from "@/lib/task-stage-synchronization";
import { TaskStageComments } from "@/components/tasks/detail/task-stage-comments";
import { TaskTestingNotes } from "@/components/tasks/detail/task-testing-notes";
import { StageHandoffButton } from "@/components/tasks/detail/stage-handoff-button";
import { StylistLibraryBrowser } from "@/components/tasks/detail/stylist-library-browser";
import { canUseStylistLibrary } from "@/lib/stylist-library";
import { TaskAiReviewGalleryActions, TaskDesignReviewDecisionButton, TaskStylistReviewBadge } from "@/components/tasks/detail/task-ai-review-controls";
import { TaskActivityTabs } from "@/components/tasks/detail/task-activity-tabs";
import { TaskModalLayout } from "@/components/tasks/detail/task-modal-layout";
import { EventHistoricalMedia, versionForHistoryEvent } from "@/components/tasks/detail/task-history-media";
import { buildTaskActivity, reworkReasonForStage, cancellationReasonForStage, type ActivityStage } from "@/lib/task-activity";
import {displayedReviewCycleNumber, isReworkMode, isReviewPhase, reviewCycleNumber, unifiedReviewStages} from "@/lib/unified-review";
import { TaskEditPanel } from "@/components/tasks/detail/task-edit-panel";
import { aiRejectionFields, aiRejectionPayload, needsStylistBypassForStatusChange, stylistBypassField, stylistVerifiedCurrentCycle } from "@/lib/ai-review";
import { fieldsForTaskEditor, payloadForTaskEditor } from "@/lib/task-field-editor";
import { sidebarSelects,taskStatusDropdownLabel,type TaskSidebarField } from "@/lib/task-detail-selects";
import { TASK_STATUS_DESTINATIONS,statusDestinationAction,statusInPlaceAction } from "@/lib/task-status-destinations";
import {hasCompletedStylistPhoto,STYLIST_PHOTO_REQUIRED_MESSAGE} from "@/lib/stylist-handoff";
import { columnsForRole,workflowStageForTask,isQueuedTaskStage,isPreparationTaskStage } from "@/lib/workflow-columns";
import { planKanbanTransition } from "@/lib/kanban-transition";
import { taskCommandDialogKey } from "@/lib/task-command-dialog-key";
import { requiresTaskVersion } from "@/lib/task-action-version";
import { FileDropzone,useUploadQueue,PendingPhotoCard,PHOTO_DETAIL_GRID_CLASS, type UploadItem } from "@/components/tasks/upload";
import { TaskPhotoCard } from "@/components/tasks/task-photo-card";
import { SignedAssetImage } from "@/components/tasks/signed-asset-image";
import { availableReworkSelection, selectableReworkSlots, validReworkSelection } from "@/lib/rework-selection";
import { statusOverrideReasonFields } from "@/lib/status-override-reason";
import { lastAvailableMaterialGallery, canChoosePhotoVersion, canCollapseMaterialGallery, hideManagerReferencesInStage, shouldShowStageMaterialGallery, galleryHandoffAction, hasSubmittableGalleryPhotos } from "@/lib/material-gallery";
import { stageMaterialSlots } from "@/lib/stage-materials";
import { selectPhotoUploadBatch, MAX_GALLERY_PHOTOS_PER_KIND, isUploadInFlight, shouldShowUploadPreview } from "@/lib/upload-limits";
import { ImageLightbox } from "@/components/image-lightbox";
import { taskErrorMessage } from "@/lib/task-errors";
import type { TaskAction,Task,TaskStatus,AssetKind,AssetSlot,AssetVersion,Profile,AppRole } from "@/lib/types";


// Kanban transitions into review / design work need the photo section visible.
const PHOTO_ACTIONS:readonly TaskAction[]=["submit_ai","approve_ai","reject_ai","submit_design","approve_design","reject_design"];
const actionNames:Record<TaskAction,string>={
 change_status:"Изменить статус",
 claim:"Взять задачу",claim_stylist:"Взять стилизацию",claim_design:"Взять дизайн",set_stylist:"Передать стилистам",route_styling:"Передать в очередь стилистов",finish_stylist:"Завершить стилизацию",
 submit_ai:"Отправить на проверку",stylist_review:"Подтвердить фото (стилист)",approve_ai:"Утвердить AI",reject_ai:"Вернуть выбранные фото",
 start_test:"Начать тестирование",finish_test:"Завершить тестирование",update_testing_notes:"Сохранить текст тестирования",assign:"Назначить исполнителя",
 submit_design:"Отправить дизайн на проверку",approve_design:"Утвердить дизайн",reject_design:"Доработать дизайн",
 update:"Изменить заявку",deadline:"Изменить дедлайн",edit_dates:"Редактировать фактическую дату",cancel:"Отменить заявку"
};
export const Route=createFileRoute("/_app/tasks/$taskId")({
 validateSearch:(search:Record<string,unknown>):{action?:TaskAction|undefined;status_target?:TaskStatus|undefined}=>({
  action:typeof search["action"]==="string" && search["action"] in actionNames
   ? search["action"] as TaskAction : undefined,
  status_target:typeof search["status_target"]==="string" &&
   TASK_STATUSES.includes(search["status_target"] as TaskStatus)
   ? search["status_target"] as TaskStatus : undefined,
 }),
 head:()=>({meta:[
  {title:"Заявка — Контент-продакшн CRM"},
  {name:"description",content:"Карточка заявки: сведения, материалы, согласование, результаты и история."},
  {property:"og:title",content:"Заявка — Контент-продакшн CRM"},
  {property:"og:description",content:"Карточка заявки на AI-контент."},
  {property:"og:type",content:"website"},
  {name:"twitter:card",content:"summary"},
 ]}),
 component:TaskPage,
});
function actionFields(action:TaskAction,task:Task,profiles:{id:string;full_name:string|null;role:string;permissions?:string[]}[],statusTarget?:TaskStatus|null,actor?:Profile):Field[]{
 const reason:Field={name:"reason",label:"Причина",type:"textarea",required:true};
 const employees=(r:string)=>profiles.filter(p=>p.role===r || (r==="creator" && p.permissions?.includes("tasks.claim")) || (r==="designer" && p.permissions?.includes("design.submit")) || (r==="stylist" && p.permissions?.includes("styling.finish"))).map(p=>({value:p.id,label:p.full_name||p.id}));
 switch(action){
 case "change_status":
  if(statusTarget==="cancelled")
   return [{...reason,label:"Причина отмены"}];
  return [
  {name:"status",label:"Новый статус",type:"select",required:true,
   options:MANUAL_STATUS_OPTIONS.filter(status=>status!==task.status).map(status=>({value:status,label:taskStatusDropdownLabel(status,task,true)})),
   ...(statusTarget && MANUAL_STATUS_OPTIONS.some(status=>status===statusTarget) &&
        statusTarget!==task.status?{defaultValue:statusTarget}:{}),
   hint:"Обход обычного маршрута; изменение попадёт в историю."},
  ...statusOverrideReasonFields(),
  ...(!stylistVerifiedCurrentCycle(task) ? [{
   ...stylistBypassField(),
   showIf:(values:Values)=>needsStylistBypassForStatusChange(task,val.str(values["status"])),
  }] : []),
 ];
 case "set_stylist":return []; // Direct handoff to a shared, unassigned queue.
 case "stylist_review":return []; // Confirm directly in the gallery.
 case "reject_ai":return aiRejectionFields();
 case "approve_ai":return []; // Management approval runs directly; no dialog.
 case "assign":return ([{name:"creator_id",label:"Креатор",type:"select",options:employees("creator")},{name:"stylist_id",label:"Стилист",type:"select",options:employees("stylist")},{name:"designer_id",label:"Дизайнер",type:"select",options:employees("designer")}] as Field[])
  .filter(field=>!actor||canAssignTaskField(task,actor,field.name as "creator_id"|"stylist_id"|"designer_id"));
 case "reject_design":return [
  {name:"reason",label:"Причина доработки",type:"textarea",required:true,
   placeholder:"Опишите, что нужно исправить в выбранных макетах"},
 ];
 case "deadline":return [{name:"deadline_at",label:"Новый дедлайн",type:"datetime",required:true},reason];
 case "edit_dates":return ([
  {name:"started_at",label:"Дата начала работы",type:"datetime",defaultValue:toDatetimeLocal(task.started_at)},
  {name:"completed_at",label:"Дата завершения",type:"datetime",defaultValue:toDatetimeLocal(task.completed_at)}
 ] as Field[]).filter(field=>!actor||canEditTaskDate(task,actor,field.name as "started_at"|"completed_at"));
 case "cancel":return [{...reason,label:"Причина отмены"}];
 case "update":return ([
 {name:"ld_article",label:"Артикул",type:"text",defaultValue:task.ld_article??""},
 {name:"product_url",label:"Ссылка на товар",type:"url",defaultValue:task.product_url??""},
 {name:"description",label:"Описание",type:"textarea",defaultValue:task.description??""},
 {name:"priority",label:"Приоритет",type:"select",options:["Low","Medium","High"].map(x=>({value:x,label:x})),defaultValue:task.priority}
 ] as Field[]).filter(field=>!actor||canEditTaskField(task,actor,field.name as "ld_article"|"product_url"|"description"|"priority"));
 default:return [];
 }
}
function payloadFor(action:TaskAction,v:Values,selected:string[],task:Task):Record<string,unknown>{
 const str=(key:string)=>val.str(v[key]);
 if(action==="change_status")return {status:str("status"),reason:str("reason"),
  bypass_reason:str("bypass_reason"),
  ...(str("workflow_stage_id")?{workflow_stage_id:str("workflow_stage_id")}:{})};
 if(action==="set_stylist")return {required:true};
 // This payload is only for an explicit workflow action dialog, never the assignee selector.
 if(action==="claim")return {advance:true};
 if(action==="claim_stylist")return task.status==="stylist"?{advance:true}:{};
 if(action==="claim_design")return {advance:true};
 if(action==="reject_ai")return aiRejectionPayload(selected,str("reason"));
 if(action==="reject_design")return {slot_ids:selected,reason:str("reason"),comment:str("comment")};
 if(action==="approve_ai")return {};
 if(action==="stylist_review")return {checked:true};
 if(action==="finish_test")return testingCompletionPayload({ ...v, notes:task.testing_notes??"" });
 if(action==="assign")return {...(str("creator_id")?{creator_id:str("creator_id")}:{}),...(str("stylist_id")?{stylist_id:str("stylist_id")}:{}),...(str("designer_id")?{designer_id:str("designer_id")}:{})};
 if(action==="deadline")return {deadline_at:val.iso(v["deadline_at"]),reason:str("reason")};
 if(action==="edit_dates")return {...("started_at" in v?{started_at:val.iso(v["started_at"])??null}:{}),...("completed_at" in v?{completed_at:val.iso(v["completed_at"])??null}:{})};
 if(action==="cancel")return {reason:str("reason")};
 if(action==="update")return Object.fromEntries(["ld_article","product_url","description","priority"]
  .filter(field=>field in v).map(field=>[field,str(field)]));
 return {};
}
function AssetThumbnail({slot,compact=false,localUpload}:{
 slot:AssetSlot;compact?:boolean;localUpload?:UploadItem|undefined;
}){
 const path=slot.current?.storage_path;
 const confirmedUploadPath=useRef<string|null>(null);
 useEffect(()=>{
  if(localUpload?.storagePath && path===localUpload.storagePath)
   confirmedUploadPath.current=localUpload.storagePath;
 },[path,localUpload?.storagePath]);
 // Reuse the in-browser blob during upload instead of showing the server
 // copy too early; otherwise fetch fresh signed URLs only near the viewport.
 const useLocal=!!localUpload?.preview && (
  localUpload.stage!=="done" || !localUpload.storagePath ||
  confirmedUploadPath.current!==localUpload.storagePath ||
  path===localUpload.storagePath
 );
 if(useLocal && localUpload?.preview)
  return <img src={localUpload.preview} alt={slot.current?.filename??"Материал"}
   className={compact?"h-16 w-16 rounded-md object-contain":"h-full w-full object-cover"}/>;
 if(!path)return <ImageIcon className="size-6 text-muted-foreground"/>;
 return <SignedAssetImage path={path} alt={slot.current?.filename??"Материал"}
  className={compact?"h-16 w-16 rounded-md object-contain":"h-full w-full object-cover"}/>;
}
// The request card opens as a large modal over the task list (the parent
// /tasks layout stays mounted). Closing returns to the list with its search kept.
function TaskModal({onClose,title,children,activityDock,details,detailsOpen=false,onDetailsToggle,editor,onEditorClose}:{
 onClose:()=>void;title:string;children:ReactNode;activityDock?:ReactNode;
 details?:ReactNode;detailsOpen?:boolean;onDetailsToggle?:()=>void;editor?:ReactNode;onEditorClose?:()=>void;
}){
 const railVisible=!!editor||(!!details&&detailsOpen);
 return <Dialog open onOpenChange={o=>{if(!o)onClose()}}>
  <DialogContent hideCloseButton aria-describedby={undefined}
   onEscapeKeyDown={e=>{if(editor){e.preventDefault();onEditorClose?.()}}}
   className="flex h-[100dvh] max-h-[100dvh] w-full max-w-none flex-col gap-0 overflow-hidden p-0 sm:h-[94dvh] sm:max-h-[94dvh] sm:w-[95vw] sm:max-w-[1500px] sm:rounded-xl">
   <DialogHeader className="flex shrink-0 flex-row items-center gap-3 space-y-0 border-b px-4 py-3 text-left sm:px-6">
    <DialogTitle className="mr-auto min-w-0 flex-1 truncate text-xs font-medium leading-5 text-muted-foreground sm:text-sm" title={title}>
     {title}
    </DialogTitle>
    {details&&<Button type="button" variant="ghost" size="sm" aria-controls="task-details-rail"
     aria-expanded={railVisible} aria-label={railVisible&&!editor?"Скрыть сведения":"Показать сведения"}
     onClick={editor?onEditorClose:onDetailsToggle}>
     {railVisible&&!editor?<PanelRightClose className="size-4"/>:<PanelRightOpen className="size-4"/>}
     <span className="hidden sm:inline">Сведения</span>
    </Button>}
    <DialogClose asChild><Button variant="outline" size="icon" aria-label="Закрыть карточку заявки" className="size-8 shrink-0">
     <X className="size-4" aria-hidden="true"/>
    </Button></DialogClose>
   </DialogHeader>
   <TaskModalLayout activityDock={activityDock}
    rail={railVisible?<aside id="task-details-rail"
     aria-label={editor?"Редактирование сведений":"Сведения заявки"}
     className="absolute inset-y-0 right-0 z-20 flex w-full min-h-0 flex-col overflow-y-auto border-l bg-background shadow-xl sm:w-[340px] md:relative md:shrink-0 md:shadow-none lg:w-[370px]"
    >{editor??details}</aside>:null}>
    {children}
   </TaskModalLayout>
  </DialogContent>
 </Dialog>;
}
type GalleryPreviewEntry = {
 slot: AssetSlot;
 version: AssetVersion;
};
type TaskLightboxPreview = {
 url: string;
 name: string;
 path: string;
 entries?: GalleryPreviewEntry[];
 index?: number;
};

function TaskPage(){
 const {taskId}=Route.useParams();
 const requested=Route.useSearch();
 const navigate=useNavigate({from:"/tasks/$taskId"});
 const me=useMe(),qc=useQueryClient();
 const detail=useTask(taskId);
 const task=detail.task;
 const taskError=(message:string)=>toast.error(taskErrorMessage(task?.number,message));
 // Follow the permission rules in public.local_gateway before fetching protected data.
 const slots=useSlots(taskId);
 const activity=useTaskActivity(taskId,!!task);
 // Use the same stage visits for rendering and for resetting gallery defaults.
 // A new visit can have the same status/substage as an earlier visit.
 const stages=useMemo(
  ()=>task?buildTaskActivity(activity.data??[],[],task.status,task.created_at):[],
  [activity.data,task?.id,task?.status,task?.created_at],
 );
 const visibleStages=useMemo(()=>unifiedReviewStages(stages),[stages]);
 const currentVisitId=visibleStages[0]?.id;
 const canReadHistory=hasPermission(me,"history.view");
 const canReadLogs=hasPermission(me,"logs.view");
 const taskHistory=useTaskHistory(taskId,!!task&&canReadHistory);
 const taskLogs=useTaskLogs(taskId,!!task&&canReadLogs);
 const stageComments=useStageComments(taskId,!!task&&canSeeComments(me));
 // Resolve custom role titles once, retaining local labels as a fallback.
 const commentRoleNames=useQuery({
   queryKey:["comment-role-names"],
   queryFn:async()=>{
     const roles=await gateway<{slug:string;name:string}[]>("roles");
     return new Map(roles.map(role=>[role.slug,role.name]));
   },
   staleTime:60_000,
   enabled:canSeeComments(me),
 });
 const mutation=useTaskAction(taskId,task?.number),uploads=useUploadQueue(taskId);
 // Reuse the task-list role settings, not a hardcoded per-role whitelist.
 // A transfer out of the configured columns revokes modal read access.
 const roleColumnsQuery=useQuery({
   queryKey:["rbac","roles"],
   queryFn:()=>gateway<AppRole[]>("roles"),
   enabled:me.role!=="superuser",
   staleTime:15_000,
   refetchInterval:60_000,
 });
 const configuredRoleColumns=columnsForRole(me.role,
  roleColumnsQuery.data?.find(role=>role.slug===me.role)?.workflow_columns);
 const roleColumnsReady=me.role==="superuser"||roleColumnsQuery.isSuccess;
 const roleGrants=useQuery({
   queryKey:["rbac","assignments"],
   queryFn:async()=>{
    return gateway<{role_slug:string;permission_key:string}[]>("role_grants");
   },staleTime:15_000
 });
 // Restricted list: assignment rights do not imply access to all staff data.
 const managerCandidates=useQuery({
   queryKey:["manager-candidates"],
   queryFn:()=>gateway<{id:string;full_name:string|null;role:string;active:boolean}[]>("manager_candidates"),
   staleTime:60_000,
   enabled:hasPermission(me,"tasks.add_manager")||hasPermission(me,"tasks.assign_manager"),
 });
 // Photos are displayed directly in the workflow stages, not in a nested disclosure.
 const openPhotos=()=>scrollToTaskModalElement(document.getElementById("current-stage-photos"));
 const [detailsOpen,setDetailsOpen]=useState(true);
 useEffect(()=>{
  if(window.matchMedia("(max-width: 767px)").matches)setDetailsOpen(false);
 },[]);
 const [active,setActive]=useState<TaskAction|null>(null),[selected,setSelected]=useState<string[]>([]);
 const [preview,setPreview]=useState<TaskLightboxPreview|null>(null);
 const [previewBusy,setPreviewBusy]=useState(false);
 const previewRequest=useRef(0);
 // Manager rejection uses an independent dialog context.
 const [aiReworkRole,setAiReworkRole]=useState<"manager"|null>(null);
 // Manual gallery changes remain local to the current workflow substage.
 // Moving to the next substage reapplies default gallery visibility.
 const [galleryOverrides,setGalleryOverrides]=useState<Record<string,boolean>>({});
 // Per-modal source switch; never affects other galleries or roles.
 const [stylistPhotoSource,setStylistPhotoSource]=useState<"computer"|"library">("library");
 const [libraryImportBusy,setLibraryImportBusy]=useState(false);
 const [fieldEditor,setFieldEditor]=useState<{action:TaskAction;fieldLabel:string;focusField?:string}|null>(null);
 const [statusOverrideTarget,setStatusOverrideTarget]=useState<TaskStatus|null>(null);
 const [savingSidebarField,setSavingSidebarField]=useState<TaskSidebarField|null>(null);
 const [removing,setRemoving]=useState<{id:string;filename:string}|null>(null);
 const [removeBusy,setRemoveBusy]=useState(false);
 useEffect(()=>{setFieldEditor(null)},[taskId,task?.status]);
 useEffect(()=>{
  setStylistPhotoSource("library");
 },[taskId,task?.status,task?.workflow_stage_id]);
 useEffect(()=>{setSelected([]);setAiReworkRole(null)},[taskId,task?.status]);
 useEffect(()=>{
  // A task can enter the same stage again after rework or a manual override.
  // Stage transitions always reapply the default active/past gallery state.
  setGalleryOverrides({});
 },[taskId,task?.status,task?.workflow_stage_id,currentVisitId]);
 const submitDesign=async()=>{
  if(mutation.isPending)return;
  if(slots.isSuccess && !(slots.data??[]).some(slot=>slot.kind==="design" && !!slot.current_version_id)){
   openPhotos();
   taskError("Перед отправкой на проверку загрузите хотя бы один файл дизайна");
   return;
  }
  if(task?.status==="design_rework" && (slots.data??[]).some(slot=>slot.kind==="design" &&
     (!slot.current_version_id || slot.review_state==="rejected"))){
   openPhotos();
   taskError("Замените все отклонённые фотографии дизайна перед повторной проверкой");
   return;
  }
  if(uploads.items.some(item=>item.kind==="design" && isUploadInFlight(item.stage))){
   taskError("Дождитесь завершения загрузки дизайна");
   return;
  }
  try{
   await mutation.mutateAsync({action:"submit_design",success:"Дизайн отправлен на проверку"});
  }catch{
   // useTaskAction already displays the server error.
  }
 };
 // A Kanban drop may open a form but must never execute a workflow action
 // solely because URL parameters were supplied. Revalidate live permissions
 // and the requested transition before presenting any command dialog.
 useEffect(()=>{
  if(!requested.action||!task)return;
  const target=requested.status_target;
  const plan=target?planKanbanTransition(task,target,me):null;
  if(target&&plan?.action===requested.action&&!plan.immediate){
   if(requested.action==="reject_ai"||requested.action==="reject_design"){
    openPhotos();
    toast.warning(taskErrorMessage(task.number,
     "Выберите фотографии для доработки в галерее, затем подтвердите решение"));
   }else{
    if(PHOTO_ACTIONS.includes(requested.action))openPhotos();
    if(requested.action==="change_status")setStatusOverrideTarget(target);
    setActive(requested.action);
   }
  }else if(availableActions(task,me).includes(requested.action) &&
     (PHOTO_ACTIONS.includes(requested.action)||requested.action==="stylist_review")){
   openPhotos();
  }
  void navigate({to:"/tasks/$taskId",params:{taskId},
   search:prev=>({...prev,action:undefined,status_target:undefined}),
   replace:true,resetScroll:false});
 },[task,requested.action,requested.status_target,me,taskId,navigate]);
 const close=()=>{void navigate({to:"/tasks",search:({action:_action,status_target:_status_target,...prev})=>prev,replace:true,resetScroll:false});};
 useCloseTaskModalOnStatusAccessLoss({
  taskId,queryError:detail.error,notFound:detail.isSuccess&&!task,
  onClose:close,
  currentTask:task,viewer:me,
  configuredColumns:configuredRoleColumns,roleColumnsReady,
 });
 if(detail.isPending)return <TaskModal onClose={close} title="Заявка"><LoadingState/></TaskModal>;
 if(detail.error)return <TaskModal onClose={close} title="Заявка"><ErrorState error={detail.error} onRetry={()=>detail.refetch()}/></TaskModal>;
 if(!task)return <TaskModal onClose={close} title="Заявка"><EmptyState title="Заявка не найдена или недоступна"/></TaskModal>;
 const actions=availableActions(task,me);
 const editField=(action:TaskAction,fieldLabel:string,focusField?:string)=>
  actions.includes(action) &&
  !(action==="update" && focusField && !canEditTaskField(task,me,focusField as "ld_article"|"product_url"|"description"|"priority")) &&
  !(action==="assign" && focusField && !canAssignTaskField(task,me,focusField as "creator_id"|"stylist_id"|"designer_id")) &&
  !(action==="edit_dates" && focusField && !canEditTaskDate(task,me,focusField as "started_at"|"completed_at")) ? ()=>{
   setSelected([]);
   setActive(null);

   setFieldEditor({action,fieldLabel,...(focusField?{focusField}:{})});
  } : undefined;
 const regularProfiles=detail.profiles.list.map(p=>({
  ...p,
  permissions:p.role==="superuser"?["tasks.claim","design.submit","styling.finish","tasks.create"]:
   (roleGrants.data??[]).filter(x=>x.role_slug===p.role).map(x=>x.permission_key),
 }));
 const managerProfiles=(managerCandidates.data??[]).map(person=>{
  const known=regularProfiles.find(candidate=>candidate.id===person.id);
  return {...known,...person,telegram:known?.telegram??null,
   permissions:Array.from(new Set([...(known?.permissions??[]),"tasks.create"]))} as Profile;
 });
 const availableProfiles=[...new Map([...regularProfiles,...managerProfiles].map(person=>[person.id,person])).values()];
 const stylistHasPhoto=hasCompletedStylistPhoto(slots.data);
 const sidebarChoices=sidebarSelects(task,me,availableProfiles,actions,{
  stylistHasPhoto:slots.isSuccess&&stylistHasPhoto,
 });
 const uploadKinds=uploadableKinds(task,me);
 // Library selection has an independent role grant, not a producer assignment.
 const canBrowseStylistLibrary=canUseStylistLibrary(task,me);
 const grouped=Object.entries(ASSET_KIND_LABELS) as [AssetKind,string][];
 const aiSlots=(slots.data??[]).filter(s=>s.kind==="ai");
 const designSlots=(slots.data??[]).filter(s=>s.kind==="design");
 const reworkAction=availableReworkSelection(task.status,actions);
 const canStylistCheck=actions.includes("stylist_review");
 const canClaimStylistReview=task.status==="review" && actions.includes("claim_stylist") && !task.stylist_id;
 const claimStylistReview=async()=>{
  if(!canClaimStylistReview||mutation.isPending)return;
  try {
   await mutation.mutateAsync({action:"claim_stylist",payload:{expected_version:task.version},
     success:"Вы назначены стилистом для проверки"});
   await Promise.all([
    qc.invalidateQueries({queryKey:qk.task(taskId)}),
    qc.invalidateQueries({queryKey:qk.taskPart(taskId,"activity")}),
    qc.invalidateQueries({queryKey:qk.tasks}),
   ]);
  } catch { /* useTaskAction displays the server error. */ }
 };
 const reviewableSlots=selectableReworkSlots(slots.data??[],reworkAction);
 const selectedReviewIds=validReworkSelection(selected,reviewableSlots);
 const toggleSelectedPhoto=(id:string)=>setSelected(previous=>
  previous.includes(id)?previous.filter(value=>value!==id):[...previous,id]
 );
 const canDiscuss=canSeeComments(me);
 const approveAllAsStylist=async()=>{
  if(!canStylistCheck||task.status!=="review"||
     stylistVerifiedCurrentCycle(task)||
     mutation.isPending||slots.isPending)return;
  if(!aiSlots.some(slot=>!!slot.current)){
   taskError("Для утверждения нужны AI-изображения");
   return;
  }
  try{
   await mutation.mutateAsync({action:"stylist_review",payload:{checked:true},
    success:"Все фотографии утверждены стилистом"});
   setSelected([]);
   await Promise.all([
    qc.invalidateQueries({queryKey:qk.task(taskId)}),
    qc.invalidateQueries({queryKey:qk.taskPart(taskId,"activity")}),
    qc.invalidateQueries({queryKey:qk.tasks}),
   ]);
  }catch{
   // Authorization, concurrent updates and media completeness are validated on the server.
  }
 };
 const confirm=async(v:Values,command:TaskAction|null=active,editorField?:string)=>{
  if(!command)return;
  if((command==="reject_ai"||command==="reject_design")&&
     (command!==reworkAction||selectedReviewIds.length===0))
   throw new Error("Выберите хотя бы одну фотографию для доработки");
  if(command==="assign"&&!val.str(v["creator_id"])&&!val.str(v["stylist_id"])&&!val.str(v["designer_id"]))throw new Error("Выберите исполнителя");
  const payload=(editorField?payloadForTaskEditor(command,editorField,v):null) ??
   payloadFor(command,v,command==="reject_ai"||command==="reject_design"?selectedReviewIds:selected,task);
  if(command==="change_status"&&statusOverrideTarget==="cancelled")
   payload["status"]="cancelled";
  if((command==="cancel"||
      (command==="change_status"&&payload["status"]==="cancelled"))&&
     !val.str(v["reason"]))
   throw new Error("Укажите причину отмены заявки");
  if(command==="reject_ai" && aiReworkRole)payload["reviewer_role"]=aiReworkRole;
  if(requiresTaskVersion(command))payload["expected_version"]=task.version;
  await mutation.mutateAsync({action:command,payload,success:"Действие выполнено"});
  // Close the action modal BEFORE clearing the reviewer/selection or
  // refetching the task; otherwise a changed dialog key opens a second
  // blank rejection form while the original submission is still settling.
  setActive(null);
  setStatusOverrideTarget(null);
  setSelected([]);
  setAiReworkRole(null);
  await Promise.all([qc.invalidateQueries({queryKey:qk.task(taskId)}),qc.invalidateQueries({queryKey:qk.taskPart(taskId,"activity")}),qc.invalidateQueries({queryKey:qk.tasks})]);
 };
 const decideAiReview=(decision:"approve_ai"|"reject_ai")=>{
  if(task.status!=="review"||!actions.includes(decision)||mutation.isPending)return;
  // The manager button must never use the stylist-only rejection grant.
  if(decision==="reject_ai"&&(!hasPermission(me,"ai.reject")||selectedReviewIds.length===0))return;
  if(decision==="approve_ai"){
   if(uploads.items.some(item=>item.kind==="ai" && isUploadInFlight(item.stage))){
    taskError("Дождитесь завершения загрузки AI-фотографий");
    return;
   }
   // The manager's authorization and the complete photo set are validated
   // atomically on the server. No secondary "Утвердить AI" modal is needed.
   void confirm({},"approve_ai").catch(()=>{
    // useTaskAction already shows the server error.
   });
   return;
  }
  setAiReworkRole("manager");
  // Returning selected images to the creator still requires a reason.
  setActive("reject_ai");
 };
 const decideDesignReview=(decision:"approve_design"|"reject_design")=>{
  if(task.status!=="design_review"||!actions.includes(decision)||mutation.isPending||slots.isPending)return;
  if(decision==="reject_design"){
   // Keep the selected-photo rejection dialog with its mandatory reason.
   if(!selectedReviewIds.length)return;
   setActive(decision);
  }else{
   if(uploads.items.some(item=>item.kind==="design" && isUploadInFlight(item.stage))){
    taskError("Дождитесь завершения загрузки макетов перед утверждением");
    return;
   }
   // Deliberate approval of the entire design set from the gallery header.
   void confirm({},"approve_design").catch(()=>{
    // The action hook already reports server errors and authorization changes.
   });
  }
 };
 const handoffToCreator=async()=>{
  if(task.status!=="stylist"||!actions.includes("finish_stylist")||mutation.isPending)return;
  if(libraryImportBusy){taskError("Дождитесь добавления фотографий из библиотеки");return;}
  if(uploads.items.some(item=>item.kind==="stylist_reference"&&isUploadInFlight(item.stage))){
   taskError("Дождитесь завершения загрузки референсов стилиста");
   return;
  }
  if(!slots.isSuccess){
   taskError("Не удалось проверить фотографии стилиста. Обновите галерею и повторите попытку");
   return;
  }
  if(!hasCompletedStylistPhoto(slots.data)){
   openPhotos();
   taskError(STYLIST_PHOTO_REQUIRED_MESSAGE);
   return;
  }
  try{await confirm({},"finish_stylist");}
  catch{ /* The server validates the assigned stylist and reports failures. */ }
 };
 const finishTesting=async()=>{
  if(task.status!=="testing"||!actions.includes("finish_test")||
     mutation.isPending||slots.isPending)return;
  if(uploads.items.some(item=>item.kind==="test_screenshot"&&isUploadInFlight(item.stage))){
   taskError("Дождитесь завершения загрузки скриншотов тестирования");
   return;
  }
  // Testing notes already live in their own section. Retain that text in
  // the final result without reopening the obsolete completion form.
  try{await confirm({},"finish_test");}
  catch{ /* useTaskAction reports authorization and concurrent-update errors. */ }
 };
 const submitAiForReview=async()=>{
  if(!["in_progress","rework"].includes(task.status)||!actions.includes("submit_ai")||
     mutation.isPending||slots.isPending)return;
  if(uploads.items.some(item=>item.kind==="ai" && isUploadInFlight(item.stage))){
   taskError("Дождитесь завершения загрузки фотографий");
   return;
  }
  if(slots.isSuccess&&!(slots.data??[]).some(slot=>slot.kind==="ai"&&!!slot.current_version_id)){
   openPhotos();
   taskError("Перед отправкой на проверку загрузите хотя бы одно AI-изображение");
   return;
  }
  if(task.status==="rework"&&(slots.data??[]).some(slot=>slot.kind==="ai" && !!slot.current &&
    slot.review_state==="rejected")){
   openPhotos();
   taskError("Замените все отклонённые AI-изображения перед повторной проверкой");
   return;
  }
  try{await confirm({},"submit_ai");}
  catch{ /* useTaskAction reports the server rejection */ }
 };
 const saveSidebarDate=async(field:EditableTaskDate,value:string|null,reason:string)=>{
  const action:TaskAction=field==="deadline_at"?"deadline":"edit_dates";
  if(!actions.includes(action) || (field!=="deadline_at" && !canEditTaskDate(task,me,field)))
   throw new Error("Нет прав на редактирование этой даты");
  if(field==="deadline_at"&&(!value||!reason.trim())){
   throw new Error("Для изменения срока укажите дату и причину");
  }
  await mutation.mutateAsync({
   action,
   payload:{
    [field]:value,
    ...(field==="deadline_at"?{reason:reason.trim()}:{}),
    expected_version:task.version,
   },
   success:"Дата обновлена",
  });
  await Promise.all([
   qc.invalidateQueries({queryKey:qk.task(taskId)}),
   qc.invalidateQueries({queryKey:qk.taskPart(taskId,"activity")}),
   qc.invalidateQueries({queryKey:qk.tasks}),
  ]);
 };
 const selectSidebarValue=async(field:TaskSidebarField,value:string)=>{
  if(savingSidebarField||mutation.isPending)return;
  const config=sidebarChoices[field];
  if(!config.editable || value===config.value || !config.options.some(option=>option.value===value && !option.disabled))return;
  setSavingSidebarField(field);
  try{
   if(field==="manager_id"||field==="secondary_manager_id"){
    if(field==="manager_id"&&!hasPermission(me,"tasks.assign_manager") ||
       field==="secondary_manager_id"&&!hasPermission(me,"tasks.add_manager"))return;
    if(field==="manager_id") await assignTaskManager(taskId,value,task.version);
    else await assignSecondaryTaskManager(taskId,value||null,task.version);
    toast.success(taskErrorMessage(task.number,
      field==="secondary_manager_id"?(value?"Второй менеджер назначен":"Второй менеджер удалён"):"Менеджер назначен"));
    await Promise.all([
     qc.invalidateQueries({queryKey:qk.task(taskId)}),
     qc.invalidateQueries({queryKey:qk.taskPart(taskId,"activity")}),
     qc.invalidateQueries({queryKey:qk.tasks}),
    ]);
   }else if(field==="status"){
    const sameStageAction=statusInPlaceAction(task,me,actions,value);
    if(sameStageAction){
     await confirm(sameStageAction==="route_styling"?{}:{advance:true},sameStageAction);
     return;
    }
    const destination=TASK_STATUS_DESTINATIONS.find(option=>option.value===value);
    if(!destination)return;
    const action=statusDestinationAction(task,me,actions,value,slots.isSuccess&&stylistHasPhoto);
    if(!action)return;
    const target=destination.status;
    if(action==="route_styling"||action==="set_stylist"){
     await confirm({},action);
    }else if(action==="claim_stylist"){
     // Only an explicit choice starts styling, never self-assignment alone.
     await confirm({advance:true},"claim_stylist","status");
    }else if(action==="change_status"){
     if(target==="cancelled"){
      // Status override must collect a cancellation reason before mutation.
      setStatusOverrideTarget("cancelled");
      setActive("change_status");
      return;
     }
     // A switch between the two styling substages is an audited same-status
     // override. Other stages are carried by the canonical task.status.
     const values:Values=value==="styling.queue"||value==="styling.active"
      ?{status:"stylist",workflow_stage_id:value}:{status:target};
     if(needsStylistBypassForStatusChange(task,target)){
      setStatusOverrideTarget(target);
      setActive("change_status");
     }else{
      await confirm(values,"change_status","status");
     }
    }else if(action==="reject_ai"||action==="reject_design"){
     openPhotos();
     if(!selectedReviewIds.length)
      taskError("Выберите фотографии для доработки в галерее, затем повторите выбор статуса");
     else setActive(action);
    }else if(action==="submit_design"){
     await submitDesign();
    }else if(action==="claim"||action==="claim_design"){
     await confirm({advance:true},action);
    }else if(action==="finish_stylist"){
     await handoffToCreator();
    }else if(action==="start_test"||action==="finish_test"||
       action==="approve_ai"||action==="approve_design"||action==="submit_ai"){
     // Standard workflow actions retain their own authorizations and checks.
     await confirm({},action);
    }else if(action==="cancel"){
     setActive("cancel"); // A cancellation reason is mandatory.
    }
   }else if(field==="priority"){
    if(!canEditTaskField(task,me,"priority"))return;
    await confirm({priority:value},"update","priority");
   }else if(actions.includes("assign") && canAssignTaskField(task,me,field as "creator_id"|"stylist_id"|"designer_id")){
    await confirm({[field]:value},"assign",field);
   }else{
    const claim=config.claimAction;
    // Non-assigners have exactly one possible assignee: themselves.
    if(!claim || value!==me.id || !actions.includes(claim))return;
    await mutation.mutateAsync({
     action:claim,
     // Self-assignment must not change the workflow stage.
     payload:claim==="claim_stylist"&&task.status==="review"
      ?{expected_version:task.version}:{},
     success:"Вы назначены исполнителем заявки",
    });
   }
  }catch(error){
   // useTaskAction already reports task-command errors; manager uses the separate RPC.
   if(field==="manager_id"||field==="secondary_manager_id"){
    taskError(error instanceof Error ? error.message : "Не удалось назначить менеджера");
    await qc.invalidateQueries({queryKey:qk.task(taskId)});
   }
  }finally{
   setSavingSidebarField(null);
  }
 };
 const closePhotoPreview=()=>{
  previewRequest.current+=1;
  setPreview(null);
  setPreviewBusy(false);
 };
 const openPreviewEntry=async(entries:GalleryPreviewEntry[],index:number)=>{
  const item=entries[index];
  if(!item || item.version.file_purged_at)return;
  const request=++previewRequest.current;
  setPreviewBusy(true);
  try{
   const url=await signedUrl(item.version.storage_path);
   if(request!==previewRequest.current)return;
   setPreview({url,name:item.version.filename,path:item.version.storage_path,entries,index});
  }catch(error){
   if(request===previewRequest.current)taskError(error instanceof Error?error.message:"Не удалось открыть фотографию");
  }finally{
   if(request===previewRequest.current)setPreviewBusy(false);
  }
 };
 const openGalleryPhoto=(
  group:AssetSlot[],selectedSlot:AssetSlot,version:AssetVersion,
 )=>{
  const entries:GalleryPreviewEntry[]=group.filter(slot=>!!slot.current && !slot.current.file_purged_at)
   .map(slot=>({slot,version:slot.current!}));
  const selectedIndex=entries.findIndex(item=>item.slot.id===selectedSlot.id);
  if(selectedIndex<0)return;
  entries[selectedIndex]={...entries[selectedIndex]!,version};
  void openPreviewEntry(entries,selectedIndex);
 };
 const downloadPreviewPath=async(path:string,name:string)=>{
  try{
   const url=await signedUrl(path,name);
   const anchor=document.createElement("a");
   anchor.href=url;
   anchor.rel="noopener noreferrer";
   anchor.target="_blank";
   anchor.click();
  }catch(error){taskError(error instanceof Error?error.message:"Нет доступа")}
 };
 const downloadPhoto=(version:AssetVersion)=>downloadPreviewPath(version.storage_path,version.filename);
 const submitStageComment=async(stageId:string,body:string,photos:File[]=[])=>{
  if(photos.length>0&&isPreparationTaskStage(task))
   throw new Error("Загрузка фотографий на этапе «К выполнению» недоступна");
  if(!canSeeComments(me)||!hasPermission(me,"comments.write")) {
   throw new Error("Нет прав на комментарии этапа");
  }
  if(photos.length>15)throw new Error("Не более 15 фотографий к комментарию");
  // Upload sequentially with CRM authentication, then publish the comment.
  const attachments: Awaited<ReturnType<typeof uploadCommentPhoto>>[]=[];
  try {
   for(const file of photos)attachments.push(await uploadCommentPhoto(taskId,stageId,file));
   await addStageComment(taskId,stageId,body,photos.length?attachments:undefined);
   await qc.invalidateQueries({queryKey:qk.taskPart(taskId,"stage_comments")});
  } catch(error) {
   if(attachments.length) {
    try { await cleanupCommentPhotos(attachments.map(photo=>photo.storage_path)); }
    catch(cleanupError){console.error("Could not clean unattached comment photos",cleanupError)}
   }
   throw error;
  }
 };
 const confirmRemove=async()=>{
  if(!removing || removeBusy)return;
  setRemoveBusy(true);
  ;
  try{
   const outcome=await removeAsset(taskId,removing.id);
   // Remove the deleted tile immediately, before refetches can render stale
   // slot data or a finished/failed upload overlay from the local queue.
   uploads.discardForSlot(removing.id);
   qc.setQueryData<AssetSlot[]>(qk.taskPart(taskId,"slots"),previous=>
    previous?.filter(slot=>slot.id!==removing.id));
   await Promise.all([
    qc.invalidateQueries({queryKey:qk.taskPart(taskId,"slots")}),
    qc.invalidateQueries({queryKey:qk.taskPart(taskId,"activity")}),
    qc.invalidateQueries({queryKey:qk.task(taskId)}),
    qc.invalidateQueries({queryKey:qk.tasks}),
   ]);
   toast.success(taskErrorMessage(task.number,outcome.mode==="hard"
    ? "Фотография и её версии удалены из хранилища"
    : "Фотография скрыта из материалов. История сохранена."));
   setSelected(prev=>prev.filter(id=>id!==removing.id));
   setRemoving(null);
  }catch(error){
   const message=error instanceof Error?error.message:"Не удалось удалить фотографию";

   taskError(`${message}`);
  }finally{
   setRemoveBusy(false);
  }
 };
 const upload=async(kind:AssetKind,files:File[],slotId?:string)=>{
  if(!uploadKinds.includes(kind)){
   taskError(kind==="stylist_reference"&&task.status==="stylist"&&task.workflow_stage_id!=="styling.active"
    ?"Фотографии стилиста можно добавлять только после перехода в «В работе»"
    :"Добавление фотографий недоступно на этом этапе");
   return false;
  }
  const current=(slots.data??[]).filter(slot=>slot.kind===kind && !!slot.current).length;
  const pending=uploads.items.filter(item=>item.kind===kind&&!item.replacingSlotId &&
    shouldShowUploadPreview(item.stage,!!slots.data?.some(slot=>
     slot.id===item.savedSlotId && !!slot.current))).length;
  const batch=slotId?selectPhotoUploadBatch(files,0):selectPhotoUploadBatch(files,current,pending,MAX_GALLERY_PHOTOS_PER_KIND);
  if(batch.invalidCount)taskError(`допустимы только JPG, PNG, WebP и GIF до 15 МБ`);
  if(batch.excessCount)taskError(`не более ${MAX_GALLERY_PHOTOS_PER_KIND} фотографий в группе`);
  if(!batch.accepted.length)return false;
  openPhotos();
  const galleryKey=`${task.id}:${task.status}:${kind}`;
  setGalleryOverrides(prev=>({...prev,[galleryKey]:false}));
  const result=await uploads.enqueue(kind,batch.accepted,slotId?{slotId}:undefined);
  if(result.failed)taskError(`не удалось загрузить ${result.failed} файл(ов)`);
  await Promise.all([qc.invalidateQueries({queryKey:qk.taskPart(taskId,"slots")}),qc.invalidateQueries({queryKey:qk.taskPart(taskId,"activity")})]);
  uploads.clearDone();
  return result.ok===batch.accepted.length;
 };
 const canWriteComment=canDiscuss&&task.status!=="completed"&&task.status!=="cancelled"&&hasPermission(me,"comments.write");
 // The UI shows one review/rework section. The real statuses and every event
 // remain available to the audit/History views and server authorization.
 const reworkReason=isReworkMode(task.status)&&stages[0]
  ?reworkReasonForStage(stages[0],activity.data??[]):null;
 const cancellationReason=task.status==="cancelled"&&stages[0]
  ?cancellationReasonForStage(stages[0],activity.data??[]):null;
 const persistedCycle=task.status==="review"||task.status==="rework"
  ?task.current_cycle:task.design_cycle;
 const cycleNumber=isReviewPhase(task.status)
  ?reviewCycleNumber(task.status,activity.data??[],stages[0],persistedCycle):null;
 const displayedCycle=displayedReviewCycleNumber(cycleNumber);
 const groupForStage=(stage:ActivityStage,index:number,kind:AssetKind):AssetSlot[]=>{
  // All current files belong in the active review, including still-approved
  // originals and previously rejected files awaiting replacement.
  const currentKind=task.status==="review"||task.status==="rework"?"ai":
   task.status==="design_review"||task.status==="design_rework"?"design":null;
  if(index===0 && kind===currentKind){
   return (slots.data??[]).filter(slot=>slot.kind===kind && !!slot.current);
  }
  const originalVisit=stages.find(visit=>visit.id===stage.id)??stage;
  return stageMaterialSlots(stages,originalVisit,slots.data??[],kind);
 };
 const activityPending=activity.isPending;
 const activityError=activity.error;
 const saveArticle=async(nextArticle:string)=>{
  if(!canEditTaskField(task,me,"ld_article"))throw new Error("Нет прав на изменение артикула");
  await mutation.mutateAsync({
   action:"update",
   payload:{ld_article:nextArticle,expected_version:task.version},
   success:"Артикул обновлён",
  });
  await Promise.all([
   qc.invalidateQueries({queryKey:qk.task(taskId)}),
   qc.invalidateQueries({queryKey:qk.taskPart(taskId,"activity")}),
   qc.invalidateQueries({queryKey:qk.tasks}),
  ]);
 };
 const saveDescription=async(nextDescription:string)=>{
  if(!canEditTaskField(task,me,"description"))throw new Error("Нет прав на изменение описания");
  await mutation.mutateAsync({
   action:"update",
   payload:{description:nextDescription,expected_version:task.version},
   success:"Описание обновлено",
  });
  await Promise.all([
   qc.invalidateQueries({queryKey:qk.task(taskId)}),
   qc.invalidateQueries({queryKey:qk.taskPart(taskId,"activity")}),
   qc.invalidateQueries({queryKey:qk.tasks}),
  ]);
 };
 const saveProductUrl=async(nextUrl:string)=>{
  if(!canEditTaskField(task,me,"product_url"))throw new Error("Нет прав на изменение ссылки на товар");
  await mutation.mutateAsync({
   action:"update",
   payload:{product_url:nextUrl,expected_version:task.version},
   success:"Ссылка на товар обновлена",
  });
  await Promise.all([
   qc.invalidateQueries({queryKey:qk.task(taskId)}),
   qc.invalidateQueries({queryKey:qk.taskPart(taskId,"activity")}),
   qc.invalidateQueries({queryKey:qk.tasks}),
  ]);
 };
 return <TaskModal
  onClose={close}
  title={`Заявка №${task.number} · ${task.category?.name??"Без категории"}`}
  activityDock={!activityPending&&!activityError?<TaskActivityTabs key={taskId}
   stages={stages}
   historyStages={canReadHistory&&taskHistory.data?buildTaskActivity(taskHistory.data,[],task.status,task.created_at):[]}
   logStages={canReadLogs&&taskLogs.data?buildTaskActivity(taskLogs.data,[],task.status,task.created_at):[]}
   canReadHistory={canReadHistory} canReadLogs={canReadLogs}
   historyLoading={canReadHistory&&taskHistory.isPending}
   logsLoading={canReadLogs&&taskLogs.isPending}
   historyError={!!taskHistory.error} logsError={!!taskLogs.error}
   profiles={detail.profiles.map}
   roleNames={commentRoleNames.data}
   slots={slots.data??[]}
   stageComments={stageComments.data??[]}
   canReadComments={canDiscuss}
   onOpenPhoto={version=>{
    if(version.file_purged_at)return;
    void signedUrl(version.storage_path)
     .then(url=>setPreview({url,name:version.filename,path:version.storage_path}))
     .catch(error=>taskError(error instanceof Error?error.message:"Историческая версия недоступна"));
   }}
  />:null}
  detailsOpen={detailsOpen}
  onDetailsToggle={()=>setDetailsOpen(open=>!open)}
  details={<TaskDetailsPanel task={task} getEditor={editField}
   selects={sidebarChoices} onSelect={(field,value)=>{void selectSidebarValue(field,value);}}
   onDateSave={saveSidebarDate}
   onArticleSave={saveArticle}
   onProductUrlSave={saveProductUrl}
   onDescriptionSave={saveDescription}
   saving={!!savingSidebarField || mutation.isPending}/>} 
  onEditorClose={()=>setFieldEditor(null)}
  editor={fieldEditor&&actions.includes(fieldEditor.action)?<TaskEditPanel
   taskNumber={task.number}
   key={`${taskId}:${fieldEditor.action}:${fieldEditor.focusField??""}`}
   title={fieldEditor.action==="assign" ? `Назначить: ${fieldEditor.fieldLabel}` : `Изменить: ${fieldEditor.fieldLabel}`}
   fieldLabel={fieldEditor.fieldLabel}
   focusField={fieldEditor.focusField}
   fields={fieldsForTaskEditor(fieldEditor.action,fieldEditor.focusField??"",task,actionFields(fieldEditor.action,task,availableProfiles,undefined,me))}
   onClose={()=>setFieldEditor(null)}
   onSubmit={async values=>{await confirm(values,fieldEditor.action,fieldEditor.focusField);setFieldEditor(null);}}
  />:null}
 >
 <div className="space-y-8">
  <section aria-label="Этапы заявки" className="space-y-4">
   {activityPending?<LoadingState label="Загружаем активность…"/>
   :activityError?<ErrorState error={activityError} onRetry={()=>{void activity.refetch();}}/>
   :<TaskActivityFeed
     key={taskStageFeedKey(task,visibleStages[0]?.id)}
     stages={visibleStages} profiles={detail.profiles.map}
     renderStageTag={(_stage,index)=>index===0 && isReviewPhase(task.status) &&
      (isReworkMode(task.status) || displayedCycle!==null)
      ? <span className="inline-flex shrink-0 items-center">
         {isReworkMode(task.status)&&<><ReviewTagDivider/><ReworkTag current underline/></>}
         {displayedCycle!==null&&<span className="ml-2 rounded-md border border-border bg-muted/50 px-2 py-0.5 text-[11px] font-medium text-muted-foreground">
          Цикл {displayedCycle}
         </span>}
        </span>
      : null}
    renderCurrentNotice={reworkReason?()=><TaskReworkReason
     reason={reworkReason.reason}
     author={reworkReason.actorId?detail.profiles.map.get(reworkReason.actorId):undefined}
     createdAt={reworkReason.createdAt}/>
     :cancellationReason?()=><TaskCancellationReason
      reason={cancellationReason.reason}
      author={cancellationReason.actorId?detail.profiles.map.get(cancellationReason.actorId):undefined}
      createdAt={cancellationReason.createdAt}/>
     :undefined}
    renderStageComments={stage=>{
     if(!canDiscuss)return null;
     if(stageComments.isPending)return <p className="border-t border-border/70 px-4 py-3 text-xs text-muted-foreground">Загружаем комментарии этапа…</p>;
     if(stageComments.error)return <div className="flex flex-wrap items-center gap-2 border-t border-border/70 px-4 py-3 text-xs text-destructive">
      Заявка №{task.number}: не удалось загрузить комментарии этапа.
      <Button type="button" size="sm" variant="outline" onClick={()=>{void stageComments.refetch();}}>Повторить</Button>
     </div>;
     return <TaskStageComments key={stage.id} stageId={stage.id} taskNumber={task.number}
      profiles={detail.profiles.map} roleNames={commentRoleNames.data} comments={stageComments.data??[]}
      hideWhenEmpty={task.status==="completed"}
      canWrite={canWriteComment}
      allowAttachments={!isPreparationTaskStage(task)}
      onSubmit={submitStageComment}/>;
    }}

    renderStageMedia={(_stage,index)=>{
     // Show media for this visit plus permitted source references: manager
     // references across stages and stylist references during creator work
     // and AI review/rework. Carried stylist photos are read-only.
     // Only the current stage's authorized material is uploadable.
     const stageKinds=grouped.filter(([kind])=>{
      // Ready and closed stages never expose manager references.
      if(hideManagerReferencesInStage(_stage.status,kind))return false;
      const stagePhotos=groupForStage(_stage,index,kind);
      const pending=index===0 && uploads.items.some(item=>
       item.kind===kind && shouldShowUploadPreview(item.stage,
        !!stagePhotos.some(slot=>slot.id===(item.savedSlotId??item.replacingSlotId) && !!slot.current)));
      const current=index===0 && task.status===_stage.status;
      const handoff=galleryHandoffAction(
       _stage.status,kind,current,actions,workflowStageForTask(task));
      const reworkSubmit=current && (
       (kind==="ai" && _stage.status==="rework" && actions.includes("submit_ai")) ||
       (kind==="design" && _stage.status==="design_rework" && actions.includes("submit_design"))
      );
      return shouldShowStageMaterialGallery(
       _stage.status,kind,stagePhotos.length>0,pending,current,
       current && (uploadKinds.includes(kind)||
         (kind==="stylist_reference"&&canBrowseStylistLibrary)),
        !!handoff || reworkSubmit,isQueuedTaskStage(task));

     });
     const visibleGalleryCount=stageKinds.length;
     // Open the LAST gallery the current user can actually see in the active
     // stage. If the stylist gallery is unavailable, manager photos open.
     const autoExpandedKind=lastAvailableMaterialGallery(
      stageKinds.map(([kind])=>kind),index===0);
     // Do not render an empty media section when a visit has no galleries.
     if(!slots.isPending && !slots.error && visibleGalleryCount===0 &&
        !(index===0 && reworkAction) && _stage.status!=="testing")return null;
     return <div id={index===0?"current-stage-photos":undefined} className="space-y-5">
    {slots.isPending?<LoadingState label="Загружаем фотографии…"/>
    :slots.error?<ErrorState error={slots.error} onRetry={()=>{void slots.refetch()}}/>
    :<div className="space-y-5">
    {stageKinds.map(([kind,label])=>{
     // Only registered current versions appear in the stage. Pending uploads render
     // in their thumbnail; empty/removed slots must not produce ghost placeholders.
     // Historical stages must show the photo version belonging to THAT visit,
     // never the current version from a later pass through the workflow.
     const group=groupForStage(_stage,index,kind);
     const enabled=index===0 && uploadKinds.includes(kind);
     const pendingNew=index===0?uploads.items.filter(item=>
      item.kind===kind && !item.replacingSlotId &&
      shouldShowUploadPreview(item.stage,
       !!group.some(slot=>slot.id===item.savedSlotId && !!slot.current))
     ):[];
     // Manual toggles win during the same workflow substage. Historic visits
     // use their own keys to avoid affecting the current gallery's state.
     const initiallyExpanded=kind===autoExpandedKind;
     const galleryKey=index===0
      ?`${task.id}:${task.status}:${kind}`
      :`${task.id}:history:${_stage.id}:${kind}`;
     const collapsed=galleryOverrides[galleryKey]??!initiallyExpanded;
     const handoff=galleryHandoffAction(_stage.status,kind,
       index===0&&task.status===_stage.status,actions,workflowStageForTask(task));
     const allowStylistLibrary=index===0&&kind==="stylist_reference"&&
      canBrowseStylistLibrary;
     const libraryOpen=allowStylistLibrary&&stylistPhotoSource==="library";
     const galleryRemaining=Math.max(0,MAX_GALLERY_PHOTOS_PER_KIND-
      (slots.data??[]).filter(slot=>slot.kind==="stylist_reference" && !!slot.current_version_id).length-
      uploads.items.filter(item=>item.kind==="stylist_reference"&&!item.replacingSlotId&&
       isUploadInFlight(item.stage)).length);
     return (
      <div id={index===0?`current-gallery-${kind}`:undefined} key={galleryKey}>
      <FileDropzone
       galleryTitle={kind==="ai"?"Креатор":label}
       galleryCollapsible={canCollapseMaterialGallery(kind,visibleGalleryCount,_stage.status)}
       galleryBadge={index===0 && kind==="ai" && task.status==="review"
        ? <TaskStylistReviewBadge verified={stylistVerifiedCurrentCycle(task)}/> : undefined}
       galleryToolbar={allowStylistLibrary?
        <div role="group" aria-label="Источник фотографий стилиста"
         className="inline-flex max-w-full flex-wrap items-center gap-1 rounded-lg border border-border bg-muted/30 p-1">
         <button type="button" aria-pressed={libraryOpen}
          onClick={()=>setStylistPhotoSource("library")}
          className={`inline-flex items-center gap-1.5 rounded-md px-2.5 py-1.5 text-xs transition-colors ${libraryOpen?"bg-primary/15 text-primary ring-1 ring-primary/60":"text-muted-foreground hover:text-foreground"}`}>
          <FolderOpen className="size-3.5"/> Из хранилища
         </button>
         <button type="button" aria-pressed={!libraryOpen}
          onClick={()=>setStylistPhotoSource("computer")}
          className={`inline-flex items-center gap-1.5 rounded-md px-2.5 py-1.5 text-xs transition-colors ${!libraryOpen?"bg-primary/15 text-primary ring-1 ring-primary/60":"text-muted-foreground hover:text-foreground"}`}>
          <Laptop className="size-3.5"/> С компьютера
         </button>
        </div> : undefined}
       galleryPanel={libraryOpen?
        <StylistLibraryBrowser key={taskId} taskId={taskId}
         remaining={galleryRemaining} onBusyChange={setLibraryImportBusy}/> :undefined}
       galleryAction={handoff
        ? <StageHandoffButton
           disabled={mutation.isPending||slots.isPending||
            (handoff==="finish_stylist"&&(!stylistHasPhoto||libraryImportBusy))||
            (handoff==="submit_ai"&&(!slots.isSuccess||
             !hasSubmittableGalleryPhotos("ai",task.status,slots.data)))||
            (handoff==="submit_design"&&(!slots.isSuccess||
             !hasSubmittableGalleryPhotos("design",task.status,slots.data)))||
            uploads.items.some(item=>item.kind===kind&&isUploadInFlight(item.stage))}
           onClick={()=>{
            if(handoff==="finish_stylist")void handoffToCreator();
            else if(handoff==="submit_ai")void submitAiForReview();
            else if(handoff==="submit_design")void submitDesign();
            else if(handoff==="finish_test")void finishTesting();
           }}>
           {handoff==="finish_stylist"?"Передать креатору":
            handoff==="finish_test"?"Завершить тестирование":"Отправить на проверку"}
          </StageHandoffButton>
        : index===0 && kind==="ai" && task.status==="review" &&
         group.some(slot=>!!slot.current) &&
         (canClaimStylistReview || canStylistCheck || actions.includes("approve_ai") || actions.includes("reject_ai"))
        ? <div className="flex flex-wrap items-center justify-end gap-2">
           {canClaimStylistReview&&<Button type="button" size="sm" variant="outline"
              disabled={mutation.isPending||slots.isPending}
              onClick={()=>{void claimStylistReview()}}>
              Назначить себя стилистом
             </Button>}
           <TaskAiReviewGalleryActions
             canVerifyStyle={canStylistCheck}
             verified={stylistVerifiedCurrentCycle(task)}
             canApprove={actions.includes("approve_ai")}
             canReject={actions.includes("reject_ai")&&hasPermission(me,"ai.reject")}
             splitReviewRoles={me.role==="superuser"}
             selectedCount={selectedReviewIds.length}
             imageCount={aiSlots.filter(slot=>!!slot.current).length}
             busy={mutation.isPending || slots.isPending}
             onApproveStylist={()=>{void approveAllAsStylist()}}
                          onDecision={decideAiReview}/>
          </div>
        : index===0 && kind==="design" && task.status==="design_review" &&
          group.some(slot=>!!slot.current) &&
          (actions.includes("approve_design") || actions.includes("reject_design"))
         ? <TaskDesignReviewDecisionButton
            canApprove={actions.includes("approve_design")}
            canReject={actions.includes("reject_design")}
            selectedCount={selectedReviewIds.length}
            imageCount={designSlots.filter(slot=>!!slot.current).length}
            busy={mutation.isPending || slots.isPending ||
             uploads.items.some(item=>item.kind==="design" && isUploadInFlight(item.stage))}
            onDecision={decideDesignReview}/>
         : index===0 && kind==="ai" && task.status==="rework" &&
           actions.includes("submit_ai")
          ? <StageHandoffButton
             disabled={mutation.isPending || !slots.isSuccess ||
              !hasSubmittableGalleryPhotos("ai",task.status,slots.data) ||
              uploads.items.some(item=>item.kind==="ai" && isUploadInFlight(item.stage))}
             onClick={()=>{void submitAiForReview()}}>
             Отправить на повторную проверку
            </StageHandoffButton>
         : index===0 && kind==="design" && task.status==="design_rework" &&
           actions.includes("submit_design")
          ? <StageHandoffButton
             disabled={mutation.isPending || !slots.isSuccess ||
              !hasSubmittableGalleryPhotos("design",task.status,slots.data) ||
              uploads.items.some(item=>item.kind==="design" && isUploadInFlight(item.stage))}
             onClick={()=>{void submitDesign()}}>
             Отправить на повторную проверку
            </StageHandoffButton>
         : undefined}
       galleryCount={group.length+pendingNew.length}
       galleryCollapsed={collapsed}
       onGalleryCollapsedChange={next=>setGalleryOverrides(prev=>({...prev,[galleryKey]:next}))}
       hideTrigger={!enabled||libraryOpen}
       disabled={!enabled||libraryOpen}
       accept="image/jpeg,image/png,image/webp,image/gif"
       hint="Добавить фото"
       onFiles={files=>{void upload(kind,files)}}
      >
       {(group.length > 0 || pendingNew.length > 0) && (
         <div className={PHOTO_DETAIL_GRID_CLASS}>
          {group.map(slot=>{
           const replacing=uploads.items.find(item=>item.replacingSlotId===slot.id && isUploadInFlight(item.stage));
           const localUpload=index===0?uploads.items.find(item=>
            item.kind===kind && item.preview && item.stage!=="error" &&
            (item.replacingSlotId===slot.id || item.savedSlotId===slot.id)):undefined;
           return slot.current?(
            <TaskPhotoCard
             key={slot.id}
             slot={slot}
             taskStatus={_stage.status}
             versionSelectionStatus={task.status}
             isCurrentStage={index===0}
             canRestoreVersion={index===0 && enabled &&
              canChoosePhotoVersion(kind,task.status,slot.review_state)}
             preview={<AssetThumbnail slot={slot} {...(localUpload?{localUpload}:{})}/>}
             selected={selectedReviewIds.includes(slot.id)}
             onToggleSelect={index===0 && reworkAction&&
              ((reworkAction==="reject_ai"&&kind==="ai")||(reworkAction==="reject_design"&&kind==="design"))&&
              !!slot.current&&!!slot.current_version_id
               ?()=>toggleSelectedPhoto(slot.id):undefined}
             canReplace={index===0 && canReplaceAsset(kind,enabled,slot.review_state,task.status)}
             canRemove={index===0 &&
              // Carried stylist references are view-only in creator/review stages.
              !(kind==="stylist_reference" &&
                ["in_progress","review","rework"].includes(_stage.status)) &&
              canRemoveAsset(task,me,kind)}
             replacing={replacing}
             profiles={detail.profiles.map}
             onOpen={version=>openGalleryPhoto(group,slot,version)}
             onDownload={version=>{void downloadPhoto(version)}}
             onRestoreVersion={async version=>{
              if(index!==0 || !enabled ||
                 !canChoosePhotoVersion(kind,task.status,slot.review_state) ||
                 version.id===slot.current_version_id || version.file_purged_at)return;
              try{
               await selectAssetVersion(taskId,slot.id,version.id);
               await Promise.all([
                qc.invalidateQueries({queryKey:qk.taskPart(taskId,"slots")}),
                qc.invalidateQueries({queryKey:qk.taskPart(taskId,"activity")}),
                qc.invalidateQueries({queryKey:qk.task(taskId)}),
               ]);
               toast.success(`Версия v${version.version_number} выбрана без повторной загрузки. Можно отправить на проверку.`);
              }catch(error){
               taskError(error instanceof Error?error.message:"Не удалось выбрать версию");
               throw error;
              }
             }}
             onReplace={files=>{void upload(kind,files,slot.id)}}
             onCancelReplacement={uploads.cancel}
             onRemove={()=>{;setRemoving({id:slot.id,filename:slot.current!.filename});}}
             onViewVersion={version=>{
              if(version.file_purged_at)return;
              openGalleryPhoto(group,slot,version);
             }}
            />
           ):null;
          })}
          {pendingNew.map(item=><PendingPhotoCard key={item.id} item={item} onCancel={uploads.cancel}/>)}
        </div>
       )}
      </FileDropzone>
      </div>
     );
    })}
    {index===0 && reworkAction&&<p className="text-xs text-muted-foreground">Нажмите на фото для доработки. Без выбора утверждается весь комплект.</p>}
    </div>}
    {_stage.status==="testing" && <TaskTestingNotes
     notes={task.testing_notes??""}
     canEdit={index===0 && actions.includes("update_testing_notes")}
     busy={mutation.isPending}
     onSave={async notes=>{
      await mutation.mutateAsync({
       action:"update_testing_notes",
       payload:{notes,expected_version:task.version},
       success:"Текст тестирования сохранён",
      });
     }}
    />}
     </div>;
    }}
   />}
  </section>

  <CommandDialog
   taskNumber={task.number}
   key={taskCommandDialogKey(taskId,active,aiReworkRole,statusOverrideTarget)}
   open={!!active&&active!=="finish_test"}
   onOpenChange={o=>{if(!o){setActive(null);setAiReworkRole(null);setStatusOverrideTarget(null)}}}
   title={active==="cancel"||(active==="change_status"&&statusOverrideTarget==="cancelled")
    ?"Отменить заявку"
    :active==="reject_ai"&&aiReworkRole
     ?"Отправить на доработку (руководитель)"
     :active?actionNames[active]:"Действие"}
   fields={active?actionFields(active,task,availableProfiles,statusOverrideTarget,me):[]}
   onSubmit={confirm}
   submitLabel={active==="cancel"||(active==="change_status"&&statusOverrideTarget==="cancelled")
    ?"Отменить заявку":"Подтвердить"}
   destructive={active==="cancel"||(active==="change_status"&&statusOverrideTarget==="cancelled")||
    active==="reject_ai"||active==="reject_design"}>
   {(active==="reject_ai"||active==="reject_design")&&<div className="space-y-2 text-sm">
    <p>Выбрано фотографий: <strong>{selectedReviewIds.length}</strong></p>
    <p className="text-muted-foreground">Выбранные материалы отправятся на доработку, остальные будут утверждены.</p>
   </div>}
  </CommandDialog>
  <AlertDialog open={!!removing} onOpenChange={open=>{if(!open&&!removeBusy){setRemoving(null);}}}>
   <AlertDialogContent>
    <AlertDialogHeader>
     <AlertDialogTitle>Заявка №{task.number}: удалить фотографию «{removing?.filename}»?</AlertDialogTitle>
     <AlertDialogDescription>
      На рабочем этапе до проверки фото удаляется без восстановления.
В остальных случаях оно исчезает из актуальных материалов, но остаётся в истории.
     </AlertDialogDescription>
    </AlertDialogHeader>
    <AlertDialogFooter>
     <AlertDialogCancel disabled={removeBusy}>Отмена</AlertDialogCancel>
     <Button type="button" variant="destructive" disabled={removeBusy} onClick={()=>{void confirmRemove()}}>
      {removeBusy?"Удаление…":"Удалить фотографию"}
     </Button>
    </AlertDialogFooter>
   </AlertDialogContent>
  </AlertDialog>
  <ImageLightbox url={preview?.url??null} name={preview?.name??"Материал заявки"}
    sourcePath={preview?.path} onClose={closePhotoPreview}
    position={preview?.index??0} total={preview?.entries?.length??1}
    busy={previewBusy||removeBusy}
    onPrevious={preview?.entries && preview.entries.length>1
     ? ()=>{void openPreviewEntry(preview.entries!, (preview.index??0)-1)}:undefined}
    onNext={preview?.entries && preview.entries.length>1
     ? ()=>{void openPreviewEntry(preview.entries!, (preview.index??0)+1)}:undefined}
    />
 </div>
 </TaskModal>;
}
