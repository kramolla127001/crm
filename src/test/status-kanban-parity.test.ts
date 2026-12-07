import {describe,expect,it} from "vitest";
import {availableActions} from "@/lib/permissions";
import {planWorkflowColumnTransition} from "@/lib/workflow-transitions";
import {sidebarSelects} from "@/lib/task-detail-selects";
import {
 TASK_STATUS_IN_PLACE_CHOICES,currentTaskStatusDestination,
 statusDestinationAction,statusDestinationMatchesCategory,statusInPlaceAction,
} from "@/lib/task-status-destinations";
import type {Profile,Task,TaskStatus} from "@/lib/types";
import type {WorkflowColumnId} from "@/lib/workflow-columns";

/** Each draggable LIVE Kanban subcolumn maps to the exact selector option.
 * Shared review columns target a review status, not a rework status.
 * Archive and aggregate columns are intentionally absent here.
 */
const columns:readonly [WorkflowColumnId,string][]=[
 ["intake.todo","to_do"],
 ["styling.queue","styling.queue"],["styling.active","styling.active"],
 ["creator.active","in_progress"],["creator.review","review"],
 ["design.queue","design.queue"],["design.active","design"],
 ["design.review","design_review"],["testing.queue","testing.queue"],
 ["testing.active","testing"],
 ["global.completed","completed"],["global.cancelled","cancelled"],
];
const people:Profile[]=[
 ["creator",["tasks.claim","styling.request","ai.submit"]],
 ["stylist",["styling.claim","styling.finish","styling.review"]],
 ["designer",["design.claim","design.submit"]],
 ["manager",["tasks.create","tasks.cancel_all","tasks.assign_stylist",
  "ai.approve","ai.reject","testing.start","testing.finish"]],
 ["manager",["tasks.cancel_own","tasks.assign_stylist"]],
 ["production_head",["tasks.status_override"]],
 ["production_head",["tasks.assign","workflow.override"]],
 ["superuser",[]],
 ["custom",["styling.request","tasks.claim","design.claim","design.submit"]],
 ["pending",[]],
].map(([role,permissions],i)=>({
 id:i===0?"creator":i===1?"stylist":i===2?"designer":i===3?"manager":`user-${i}`,
 role:role as string,permissions:permissions as string[],active:true,
 full_name:String(role),telegram:null,
} as Profile));

const stages:{status:TaskStatus;stage?:string;creator?:string|null;
 stylist?:string|null;designer?:string|null}[]=[
 {status:"to_do"},
 {status:"stylist",stage:"styling.queue",stylist:null},
 {status:"stylist",stage:"styling.queue",stylist:"stylist"},
 {status:"stylist",stage:"styling.active",stylist:"stylist"},
 {status:"in_progress",creator:null},
 {status:"in_progress",creator:"creator"},
 {status:"review",creator:"creator"},
 {status:"rework",creator:"creator"},
 {status:"ready",stage:"design.queue",designer:null},
 {status:"ready",stage:"design.queue",designer:"designer"},
 {status:"design",designer:null},
 {status:"design",designer:"designer"},
 {status:"design_review",designer:"designer"},
 {status:"design_rework",designer:"designer"},
 {status:"ready",stage:"testing.queue"},
 {status:"testing"},
 {status:"completed"},
 {status:"cancelled"},
];
const task=(stage:typeof stages[number],route:"design"|"testing"):Task=>({
 id:"task-1",number:1,version:1,created_at:"2026-11-30T09:00:00Z",
 priority:"Medium",status:stage.status,workflow_stage_id:stage.stage??null,
 creator_id:stage.creator??null,stylist_id:stage.stylist??null,
 designer_id:stage.designer??null,created_by:"manager",manager_id:"manager",
 current_cycle:2,stylist_reviewed_cycle:2,category:{route},
} as Task);

describe("Kanban drag and Status selector permission parity",()=>{
 it("exposes every permitted Kanban drop through Status for all roles and category routes",()=>{
  let checked=0;
  for(const route of ["design","testing"] as const)
   for(const stage of stages)
    for(const actor of people){
     const current=task(stage,route),actions=availableActions(current,actor);
     const picker=sidebarSelects(current,actor,[],actions,{stylistHasPhoto:true}).status;
     for(const [column,value] of columns){
      const plan=planWorkflowColumnTransition(current,column,actor);
      if(!plan)continue;
      if(!statusDestinationMatchesCategory(value,route))continue;
      const currentValue=currentTaskStatusDestination(current);
      if(value===currentValue){
       const extra=TASK_STATUS_IN_PLACE_CHOICES.find(choice=>
        choice.column===column&&choice.action===plan.action);
       // Only same-status claims and clearing an assigned stylist queue are
       // meaningful drops; every one needs its own explicit selector option.
       expect(extra,`missing same-status option for ${route}/${stage.status}/${column}/${actor.role}`)
        .toBeDefined();
       expect(statusInPlaceAction(current,actor,actions,extra!.value)).toBe(plan.action);
       expect(picker.options.find(option=>option.value===extra!.value)?.disabled).not.toBe(true);
      }else{
       const option=picker.options.find(entry=>entry.value===value);
       expect(option,`missing option ${value} for ${route}/${stage.status}/${actor.role}`)
        .toBeDefined();
       expect(option!.disabled,`disabled ${value} for ${route}/${stage.status}/${actor.role}`)
        .not.toBe(true);
       expect(statusDestinationAction(current,actor,actions,value,true),`action parity ${route}/${stage.status}/${stage.stage??"-"}/${column}/${actor.role}`).toBe(plan.action);
      }
      expect(picker.editable).toBe(true);
      checked++;
     }
    }
  expect(checked).toBeGreaterThan(100);
 });
 it("keeps the opposite category route and all archive snapshot columns unavailable",()=>{
  for(const route of ["design","testing"] as const){
   const actor=people[7]!,current=task(stages[0]!,route);
   const picker=sidebarSelects(current,actor,[],availableActions(current,actor)).status;
   const wrong=route==="design"
    ?["testing.queue","testing"]
    :["design.queue","design","design_review","design_rework"];
   for(const value of wrong){
    expect(picker.options.some(option=>option.value===value)).toBe(false);
    expect(statusDestinationAction(current,actor,availableActions(current,actor),value))
     .toBeNull();
   }
   expect(picker.options.some(option=>option.value.endsWith(".done"))).toBe(false);
  }
 });
});
