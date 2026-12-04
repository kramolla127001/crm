import {useEffect,useRef} from "react";
import {LocalApiError} from "@/lib/local-client";
import {liveColumnsForTask,workflowStageForTask,type WorkflowColumnId} from "@/lib/workflow-columns";
import type {Profile,Task} from "@/lib/types";

type ModalViewer=Pick<Profile,"id"|"role"|"active"|"permissions">;
type ModalTask=Pick<Task,
 "id"|"status"|"category"|"stylist_id"|"creator_id"|"designer_id"|"workflow_stage_id">;

/** Board columns define which workflow stages remain available in a role's
 * modal. Access is determined by configured workflow columns, irrespective
 * of the assignee or legacy tasks.view_all/tasks.view_own grants.
 * Superuser retains access across all columns.
 */
export function canRemainInTaskModalStage(
 task:ModalTask,
 viewer:ModalViewer,
 configuredColumns:readonly WorkflowColumnId[],
):boolean {
 if(!viewer.active)return false;
 if(viewer.role==="superuser")return true;
 return liveColumnsForTask(task).some(column=>configuredColumns.includes(column));
}

/** Close on server access denial/deletion, OR after a confirmed/observed
 * transition to a stage outside the viewer's role-configured columns.
 *
 * Track the prior stage separately so a freshly opened, server-authorized
 * card is never immediately dismissed because of a restrictive Kanban board.
 * When role metadata is still loading, remember the transition and decide
 * after the permissions arrive. Supports in-place status changes and remote
 * transitions reflected by task-query refetch.
 */
export function useCloseTaskModalOnStatusAccessLoss({
 taskId,queryError,notFound=false,onClose,
 currentTask,viewer,configuredColumns,roleColumnsReady=false,
}:{
 taskId:string;
 queryError?:unknown;
 notFound?:boolean;
 onClose:()=>void;
 currentTask?:ModalTask|null;
 viewer?:ModalViewer|null;
 configuredColumns?:readonly WorkflowColumnId[];
 roleColumnsReady?:boolean;
}) {
 const seen=useRef<string|null>(null);
 const closed=useRef<string|null>(null);
 const previousStage=useRef<string|null>(null);
 const stageChanged=useRef(false);
 useEffect(()=>{
  if(seen.current!==taskId){
   seen.current=taskId;
   closed.current=null;
   previousStage.current=null;
   stageChanged.current=false;
  }
  if(closed.current===taskId)return;

  if(currentTask?.id===taskId){
   const stage=workflowStageForTask(currentTask);
   if(previousStage.current!==null && previousStage.current!==stage)
    stageChanged.current=true;
   previousStage.current=stage;
  }
  const lostStageAccess=!!currentTask && stageChanged.current &&
   roleColumnsReady && currentTask.id===taskId && !!viewer &&
   !!configuredColumns &&
   !canRemainInTaskModalStage(currentTask,viewer,configuredColumns);
  if((queryError instanceof LocalApiError &&
     (queryError.status===403||queryError.status===404)) ||
     notFound || lostStageAccess){
   closed.current=taskId;
   onClose();
  }
 },[taskId,queryError,notFound,onClose,currentTask,viewer,configuredColumns,roleColumnsReady]);
}
