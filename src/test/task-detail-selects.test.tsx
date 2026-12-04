// @vitest-environment jsdom
import { afterEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen } from "@testing-library/react";
import { TaskDetailsPanel } from "@/components/tasks/detail/task-details-panel";
import { sidebarSelects, taskStatusDropdownLabel } from "@/lib/task-detail-selects";
import { STATUS_LABELS, STATUS_OPTION_LABELS } from "@/lib/labels";
import { type Profile, type Task, type TaskAction } from "@/lib/types";
import { TASK_STATUS_DESTINATIONS,statusDestinationAction,currentTaskStatusDestination,statusDestinationMatchesCategory } from "@/lib/task-status-destinations";
import {availableActions} from "@/lib/permissions";

afterEach(cleanup);

const employee = (id: string, role: string, permissions: string[] = []): Profile => ({
 id, role, permissions, full_name: id, telegram: null, active: true,
});

const profiles = [
 employee("manager", "sales_manager", ["tasks.create","tasks.edit_own"]),
 employee("creator-1", "creator", ["tasks.claim"]),
 employee("creator-2", "creator", ["tasks.claim"]),
 employee("stylist-1", "stylist", ["styling.finish", "styling.claim"]),
 employee("designer-1", "designer", ["design.submit", "design.claim"]),
 employee("head", "production_head", ["tasks.assign", "tasks.assign_manager", "tasks.add_manager", "tasks.create", "tasks.edit_all"]),
];

const task = {
 id:"task-1", number:19, status:"to_do", priority:"Medium", version:1,
 created_by:"manager", manager_id:null, initiator:profiles[0], creator_id:null,
 stylist_id:null, designer_id:null, category:{name:"Воронка",route:"testing"},
 created_at:"2026-11-18T10:00:00Z",
} as unknown as Task;

describe("Sidebar task selectors and permission boundaries", () => {
 it("grants leaders the six dropdowns, with candidate employees for their actual roles", () => {
  const actions:TaskAction[]=["change_status","update","assign"];
  const picks=sidebarSelects(task,profiles[5]!,profiles,actions);
  expect(picks.status.editable).toBe(true);
  expect(picks.status.options.map(choice=>choice.value)).toEqual(TASK_STATUS_DESTINATIONS
   .filter(o=>statusDestinationMatchesCategory(o.value,task.category?.route) &&
     (o.value===currentTaskStatusDestination(task) ||
      !!statusDestinationAction(task,profiles[5]!,actions,o.value)))
   .map(choice=>choice.value));
  expect(picks.status.options.map(choice=>choice.label).slice(0,3))
    .toEqual(["К выполнению","Стилизация: К выполнению","AI-креатор: В работе"]);
  expect(picks.status.options.some(choice=>["rework","design_rework","styling.active"].includes(choice.value)))
    .toBe(false);
  expect(picks.status.options.every(choice=>!choice.disabled)).toBe(true);
  expect(picks.priority.editable).toBe(true);
  expect(picks.manager_id.options.some(x=>x.value==="manager")).toBe(true);
  expect(picks.secondary_manager_id.editable).toBe(true);
  expect(picks.secondary_manager_id.options.some(x=>x.value==="manager")).toBe(false);
  expect(picks.creator_id.options.some(x=>x.value==="creator-1")).toBe(true);
  expect(picks.creator_id.options.some(x=>x.value==="stylist-1")).toBe(false);
  expect(picks.creator_id.selfClaimOnly).not.toBe(true);
  expect(picks.stylist_id.options.some(x=>x.value==="stylist-1")).toBe(true);
  expect(picks.designer_id.options.some(x=>x.value==="designer-1")).toBe(true);
  const onSelect=vi.fn();
  render(<TaskDetailsPanel task={task} getEditor={()=>undefined} selects={picks} onSelect={onSelect}/>);
  for(const field of ["Статус","Приоритет","Креатор","Стилист","Дизайнер"]) {
   expect(screen.getByRole("combobox",{name:`Изменить: ${field}`})).toBeInTheDocument();
  }
  expect(screen.getByRole("button",{name:"Изменить менеджеров"})).toBeInTheDocument();
  expect(screen.queryByRole("combobox",{name:"Изменить: Менеджер"})).not.toBeInTheDocument();
 });

 it("labels the ready option 'К тестированию' only in a testing category",()=>{
  const routed={...task,category:{...task.category,route:"testing"}} as Task;
  const choices=sidebarSelects(routed,profiles[5]!,profiles,["change_status"]);
  expect(choices.status.options.find(x=>x.value==="testing.queue")).toEqual({
   value:"testing.queue",label:"Тестирование: К тестированию",
  });
  expect(choices.status.options.filter(x=>["design.queue","design","design_review","design_rework"].includes(x.value))).toEqual([]);
  expect(taskStatusDropdownLabel("ready",routed)).toBe("Тестирование: К тестированию");
  expect(choices.status.options.find(x=>x.value==="completed")?.label).toBe("Завершено");
 });

 it("labels the same ready value 'К дизайну' in a design category",()=>{
  const routed={...task,category:{...task.category,route:"design"}} as Task;
  const choices=sidebarSelects(routed,profiles[5]!,profiles,["change_status"]);
  expect(choices.status.options.find(x=>x.value==="design.queue")).toEqual({
   value:"design.queue",label:"Дизайн: К выполнению",
  });
  expect(choices.status.options.filter(x=>["testing.queue","testing"].includes(x.value))).toEqual([]);
  expect(taskStatusDropdownLabel("ready",routed)).toBe("Дизайн: К выполнению");
  // Category routing changes the presentation, never the workflow status.
  expect(choices.status.options.map(x=>x.value)).toEqual(TASK_STATUS_DESTINATIONS
   .filter(o=>statusDestinationMatchesCategory(o.value,routed.category?.route) &&
     (o.value===currentTaskStatusDestination(routed) ||
      !!statusDestinationAction(routed,profiles[5]!,["change_status"],o.value)))
   .map(x=>x.value));
 });

 it("keeps the canonical Kanban title 'Готово' and a safe fallback for missing routes",()=>{
  expect(STATUS_LABELS.ready).toBe("Готово");
  expect(STATUS_OPTION_LABELS.ready).toBe("Готово");
  expect(taskStatusDropdownLabel("ready",task)).toBe("Тестирование: К тестированию");
  expect(taskStatusDropdownLabel("review",task)).toBe("AI-креатор: Проверка/Доработка");
 });

 it("offers only the permitted next stage, not arbitrary statuses, to creators", () => {
  const me=profiles[1]!;
  const picks=sidebarSelects(task,me,profiles,["claim"]);
  expect(picks.status.editable).toBe(true);
  expect(picks.status.options.filter(x=>!x.disabled).map(x=>x.value))
   .toEqual(["to_do","in_progress"]);
  expect(picks.priority.editable).toBe(false);
  expect(picks.manager_id.editable).toBe(false);
  expect(picks.stylist_id.editable).toBe(false);
  expect(picks.designer_id.editable).toBe(false);
  expect(picks.creator_id.editable).toBe(true);
  expect(picks.creator_id.selfClaimOnly).toBe(true);
  expect(picks.creator_id.options).toEqual([{value:me.id,label:"Назначить себя"}]);
  const onSelect=vi.fn();
  render(<TaskDetailsPanel task={task} getEditor={()=>undefined} selects={picks} onSelect={onSelect}/>);
  expect(screen.getByRole("combobox",{name:"Изменить: Статус"})).toBeInTheDocument();
  expect(screen.queryByRole("button",{name:"Изменить менеджеров"})).not.toBeInTheDocument();
  expect(screen.queryByRole("combobox",{name:"Изменить: Креатор"})).not.toBeInTheDocument();
  fireEvent.click(screen.getByRole("button",{name:"Назначить себя"}));
  expect(onSelect).toHaveBeenCalledExactlyOnceWith("creator_id",me.id);
 });

 it("an assigned creator still sees a deliberate start-work status choice",()=>{
  const assigned={...task,creator_id:"creator-1"} as Task;
  const me=profiles[1]!;
  const picks=sidebarSelects(assigned,me,profiles,["claim"]);
  expect(picks.status.options.filter(x=>!x.disabled).map(x=>x.value)).toEqual(["to_do","in_progress"]);
  expect(picks.status.editable).toBe(true);
  // Creator selection is now read-only: assignment itself is already complete.
  expect(picks.creator_id.editable).toBe(false);
 });
 it("a manager can assign a creator without being offered an unauthorized status change",()=>{
  const me=profiles[5]!;
  const picks=sidebarSelects(task,me,profiles,["assign"]);
  expect(picks.creator_id.editable).toBe(true);
  expect(picks.status.editable).toBe(false);
  expect(picks.status.options.filter(x=>!x.disabled)).toEqual([{value:"to_do",label:"К выполнению"}]);
 });
 it("offers creator submission to review as a status choice without unrestricted transitions",()=>{
  const creator=employee("creator-1","creator",["ai.submit"]);
  const assigned={...task,status:"in_progress",creator_id:creator.id} as Task;
  const choices=sidebarSelects(assigned,creator,profiles,["submit_ai"]);
  expect(choices.status.editable).toBe(true);
  expect(choices.status.options.filter(x=>!x.disabled).map(x=>x.value)).toEqual(["in_progress","review"]);
  expect(choices.status.options.find(x=>x.value==="completed")).toBeUndefined();
 });

 it("labels a privileged override to styling according to the preserved assignee",()=>{
  const assigned={...task,status:"in_progress",stylist_id:"stylist-1",
   workflow_stage_id:"creator.active"} as Task;
  const choices=sidebarSelects(assigned,profiles[5]!,profiles,["change_status"]);
  expect(choices.status.options.find(o=>o.value==="styling.active")?.label)
   .toBe("Стилизация: В работе");
  expect(taskStatusDropdownLabel("stylist",assigned,false))
   .toBe("Стилизация: К выполнению");
  expect(taskStatusDropdownLabel("stylist",assigned,true))
   .toBe("Стилизация: В работе");
 });
 it("maps every manually selectable status to its actual live Kanban stage",()=>{
  const picks=sidebarSelects(task,profiles[5]!,profiles,["change_status"]);
  expect(picks.status.options.map(option=>option.label))
   .toEqual(TASK_STATUS_DESTINATIONS
    .filter(o=>statusDestinationMatchesCategory(o.value,task.category?.route) &&
      (o.value===currentTaskStatusDestination(task) ||
       !!statusDestinationAction(task,profiles[5]!,["change_status"],o.value)))
    .map(option=>option.label));
  expect(picks.status.options.some(option=>option.disabled)).toBe(false);
  expect(picks.status.options.some(option=>option.value==="rework")).toBe(false);
 });
 it("distinguishes the styling queue from the active Kanban stage",()=>{
  const stylist=profiles[3]!;
  const queued={...task,status:"stylist",stylist_id:stylist.id,
   workflow_stage_id:"styling.queue"} as Task;
  const picks=sidebarSelects(queued,stylist,profiles,["claim_stylist"]);
  expect(picks.status.value).toBe("styling.queue");
  expect(picks.status.options.filter(option=>!option.disabled)).toEqual([
   {value:"styling.queue",label:"Стилизация: К выполнению"},
   {value:"styling.active",label:"Стилизация: В работе"},
  ]);
  expect(picks.status.editable).toBe(true);
  const active={...queued,workflow_stage_id:"styling.active"} as Task;
  const activeChoices=sidebarSelects(active,stylist,profiles,["finish_stylist"]).status;
  expect(activeChoices.value).toBe("styling.active");
  expect(activeChoices.options).toEqual([
   {value:"styling.active",label:"Стилизация: В работе"},
   {value:"in_progress",label:"AI-креатор: В работе"},
  ]);
 });
 it("always shows both styling stages for an authorized status administrator",()=>{
  const admin=profiles[5]!;
  for(const stage of ["styling.queue","styling.active"] as const){
   const request={...task,status:"stylist",stylist_id:"stylist-1",
    workflow_stage_id:stage} as Task;
   const picks=sidebarSelects(request,admin,profiles,["change_status"]);
   expect(picks.status.value).toBe(stage);
   expect(picks.status.options.slice(1,3)).toEqual([
    {value:"styling.queue",label:"Стилизация: К выполнению"},
    {value:"styling.active",label:"Стилизация: В работе"},
   ]);
  }
 });
 it("hides starting styling before any stylist has been assigned",()=>{
  const empty={...task,status:"stylist",stylist_id:null,
   workflow_stage_id:"styling.queue"} as Task;
  const picks=sidebarSelects(empty,profiles[5]!,profiles,["change_status"]);
  expect(picks.status.options.find(o=>o.value==="styling.active")).toBeUndefined();
  expect(picks.status.options.find(o=>o.value==="styling.queue"))
   .toEqual({value:"styling.queue",label:"Стилизация: К выполнению"});
 });
 it("fits long live Kanban stage labels inside the status selector without covering its chevron",()=>{
  const stage={...task,status:"stylist",workflow_stage_id:"styling.queue"} as Task;
  const picks=sidebarSelects(stage,profiles[5]!,profiles,["change_status"]);
  render(<TaskDetailsPanel task={stage} getEditor={()=>undefined}
   selects={picks} onSelect={vi.fn()}/>);
  const trigger=screen.getByRole("combobox",{name:"Изменить: Статус"});
  expect(trigger).toHaveClass("min-w-0","gap-2");
  expect(trigger.className).toContain("[&>span]:line-clamp-none");
  expect(trigger.className).toContain("[&>svg]:shrink-0");
  expect(trigger.querySelector("svg")).toBeInTheDocument();
  const badge=trigger.querySelector('[title="Стилизация: К выполнению"]');
  expect(badge).toBeInTheDocument();
  expect(badge).toHaveClass("whitespace-normal","break-words");
 });
 it("offers the stylist only the stage they can complete",()=>{
  const stylist=profiles[3]!;
  const styling={...task,status:"stylist",stylist_id:stylist.id} as Task;
  const choices=sidebarSelects(styling,stylist,profiles,["finish_stylist"]);
  expect(choices.status.options.filter(x=>!x.disabled).map(x=>x.value))
   .toEqual(["styling.active","in_progress"]);
  expect(choices.status.editable).toBe(true);
 });

 it("offers cancellation through the status field only when allowed",()=>{
  const manager=employee("manager","sales_manager",["tasks.cancel_own"]);
  const choices=sidebarSelects(task,manager,profiles,["cancel"]);
  expect(choices.status.options.filter(x=>!x.disabled).map(x=>x.value)).toEqual(["to_do","cancelled"]);
  expect(choices.status.editable).toBe(true);
  const noPermission=sidebarSelects(task,employee("outsider","sales_manager"),profiles,[]);
  expect(noPermission.status.editable).toBe(false);
 });

 it("displays both review substates but enters rework only via photo rejection",()=>{
  const reviewer=employee("reviewer","production_head",["ai.reject","design.reject"]);
  for(const [status,permitted,denied] of [
   ["review","rework","design_rework"],
   ["design_review","design_rework","rework"],
  ] as const){
   const current={...task,status,
    category:status==="design_review"?{route:"design"}:task.category} as Task;
   const picks=sidebarSelects(current,reviewer,profiles,
    ["change_status","reject_ai","reject_design"]);
   expect(picks.status.options.find(o=>o.value===permitted)?.disabled).not.toBe(true);
   expect(picks.status.options.find(o=>o.value===denied)).toBeUndefined();
  }
  const unrelated=sidebarSelects(task,reviewer,profiles,["change_status"]);
  expect(unrelated.status.options.find(o=>o.value==="rework")).toBeUndefined();
  expect(unrelated.status.options.find(o=>o.value==="design_rework")).toBeUndefined();
 });
 it("includes Kanban's same-stage creator and designer claims inside Status",()=>{
  const creator=profiles[1]!,designer=profiles[4]!;
  const assignedCreator={...task,status:"in_progress",creator_id:null} as Task;
  const creatorPicker=sidebarSelects(assignedCreator,creator,profiles,["claim"]).status;
  expect(creatorPicker.editable).toBe(true);
  expect(creatorPicker.options.find(option=>option.value==="claim.creator"))
   .toEqual({value:"claim.creator",label:"Взять в работу"});
  const assignedDesign={...task,status:"design",designer_id:null,
   category:{route:"design"}} as Task;
  const designerPicker=sidebarSelects(assignedDesign,designer,profiles,["claim_design"]).status;
  expect(designerPicker.editable).toBe(true);
  expect(designerPicker.options.find(option=>option.value==="claim.design"))
   .toEqual({value:"claim.design",label:"Взять в работу"});
  const {rerender}=render(<TaskDetailsPanel task={assignedCreator} getEditor={()=>undefined}
   selects={sidebarSelects(assignedCreator,creator,profiles,["claim"])}
   onSelect={vi.fn()}/>);
  expect(screen.getByRole("combobox",{name:"Изменить: Статус"})).toBeInTheDocument();
  rerender(<TaskDetailsPanel task={assignedDesign} getEditor={()=>undefined}
   selects={sidebarSelects(assignedDesign,designer,profiles,["claim_design"])}
   onSelect={vi.fn()}/>);
  expect(screen.getByRole("combobox",{name:"Изменить: Статус"})).toBeInTheDocument();
 });

 it("offers a queue reset action to assignment managers without status_override",()=>{
  const lead=employee("lead","production_head",["tasks.assign_stylist"]);
  const assigned={...task,status:"stylist",workflow_stage_id:"styling.queue",
   stylist_id:"stylist-1"} as Task;
  const picker=sidebarSelects(assigned,lead,profiles,[]).status;
  expect(picker.editable).toBe(true);
  expect(picker.options.find(option=>option.value==="route.styling"))
   .toEqual({value:"route.styling",label:"Снять назначение стилиста"});
 });
 it("allows a stylist to claim only the stylist slot while the request is in their queue", () => {
  const me=profiles[3]!;
  const inStylist={...task,status:"stylist"} as Task;
  const picks=sidebarSelects(inStylist,me,profiles,["claim_stylist"]);
  expect(picks.stylist_id.options).toEqual([{value:me.id,label:"Назначить себя"}]);
  expect(picks.stylist_id.selfClaimOnly).toBe(true);
  expect(picks.creator_id.editable).toBe(false);
  expect(picks.status.editable).toBe(true);
  expect(picks.status.options.find(option=>option.value==="styling.active")?.disabled).not.toBe(true);
  const onSelect=vi.fn();
  render(<TaskDetailsPanel task={inStylist} getEditor={()=>undefined} selects={picks} onSelect={onSelect}/>);
  expect(screen.queryByRole("combobox",{name:"Изменить: Стилист"})).not.toBeInTheDocument();
  fireEvent.click(screen.getByRole("button",{name:"Назначить себя"}));
  expect(onSelect).toHaveBeenCalledExactlyOnceWith("stylist_id",me.id);
 });

 it("shows the existing stylist without permitting a review takeover",()=>{
  const reviewer=employee("stylist-1","stylist",["styling.claim_review","styling.review"]);
  const prior=employee("stylist-old","stylist",["styling.review"]);
  const review={...task,status:"review",current_cycle:2,stylist_reviewed_cycle:null,
    stylist_id:prior.id,stylist:prior} as Task;
  const actions=availableActions(review,reviewer);
  expect(actions).not.toContain("claim_stylist");
  const picks=sidebarSelects(review,reviewer,profiles,actions);
  expect(picks.stylist_id.selfClaimOnly).not.toBe(true);
  expect(picks.stylist_id.editable).toBe(false);
  const onSelect=vi.fn();
  render(<TaskDetailsPanel task={review} getEditor={()=>undefined}
    selects={picks} onSelect={onSelect}/>);
  expect(screen.getByText("stylist-old")).toBeInTheDocument();
  expect(screen.queryByRole("button",{name:"Назначить себя"})).not.toBeInTheDocument();
  expect(onSelect).not.toHaveBeenCalled();
 });
 it("prevents stylist assignment even if a stylist has generic assignment grants",()=>{
  const stylist=employee("stylist-1","stylist",
    ["tasks.assign","tasks.assign_stylist","styling.claim_review","styling.review"]);
  const review={...task,status:"review",stylist_id:"stylist-old",
    current_cycle:2,stylist_reviewed_cycle:null} as Task;
  const picks=sidebarSelects(review,stylist,profiles,availableActions(review,stylist));
  expect(picks.stylist_id.editable).toBe(false);
  expect(picks.stylist_id.selfClaimOnly).not.toBe(true);
  expect(picks.stylist_id.options.some(choice=>choice.value===stylist.id)).toBe(false);
 });
 it("allows a manager to assign a review stylist until verification is complete",()=>{
  const lead=employee("lead","production_head",["tasks.assign_stylist"]);
  const review={...task,status:"review",current_cycle:2,
    stylist_reviewed_cycle:null,stylist_id:"stylist-old"} as Task;
  const pick=sidebarSelects(review,lead,profiles,availableActions(review,lead));
  expect(pick.stylist_id.editable).toBe(true);
  expect(pick.stylist_id.options.some(option=>option.value==="stylist-1")).toBe(true);
  const checked={...review,stylist_reviewed_cycle:2} as Task;
  expect(sidebarSelects(checked,lead,profiles,availableActions(checked,lead))
   .stylist_id.editable).toBe(false);
 });
 it("allows designers to claim only design work, and never to take an occupied slot", () => {
  const me=profiles[4]!;
  const design={...task,status:"design"} as Task;
  const free=sidebarSelects(design,me,profiles,["claim_design"]);
  expect(free.designer_id.options).toEqual([{value:me.id,label:"Назначить себя"}]);
  expect(free.designer_id.selfClaimOnly).toBe(true);
  const onSelect=vi.fn();
  const {rerender}=render(<TaskDetailsPanel task={design} getEditor={()=>undefined}
   selects={free} onSelect={onSelect} saving/>);
  expect(screen.queryByRole("combobox",{name:"Изменить: Дизайнер"})).not.toBeInTheDocument();
  expect(screen.getByRole("button",{name:"Назначить себя"})).toBeDisabled();
  rerender(<TaskDetailsPanel task={design} getEditor={()=>undefined}
   selects={free} onSelect={onSelect}/>);
  fireEvent.click(screen.getByRole("button",{name:"Назначить себя"}));
  expect(onSelect).toHaveBeenCalledExactlyOnceWith("designer_id",me.id);
  const claimed=sidebarSelects({...design,designer_id:"designer-1"},me,profiles,[]);
  expect(claimed.designer_id.editable).toBe(false);
  expect(claimed.designer_id.selfClaimOnly).not.toBe(true);
 });

 it("offers a self-claim button for an unassigned stylist during creator review",()=>{
  const stylist=profiles[3]!;
  const review={...task,status:"review",stylist_id:null,current_cycle:2,
   stylist_reviewed_cycle:null} as Task;
  const picks=sidebarSelects(review,stylist,profiles,["claim_stylist"]);
  expect(picks.stylist_id.selfClaimOnly).toBe(true);
  const onSelect=vi.fn();
  render(<TaskDetailsPanel task={review} getEditor={()=>undefined}
   selects={picks} onSelect={onSelect}/>);
  expect(screen.queryByRole("combobox",{name:"Изменить: Стилист"})).not.toBeInTheDocument();
  fireEvent.click(screen.getByRole("button",{name:"Назначить себя"}));
  expect(onSelect).toHaveBeenCalledExactlyOnceWith("stylist_id",stylist.id);
 });

 it("never gives a self-claim button without the corresponding workflow right",()=>{
  const stylist=profiles[3]!;
  const inStylist={...task,status:"stylist",stylist_id:null} as Task;
  const picks=sidebarSelects(inStylist,stylist,profiles,[]);
  expect(picks.stylist_id.selfClaimOnly).not.toBe(true);
  expect(picks.stylist_id.editable).toBe(false);
  render(<TaskDetailsPanel task={inStylist} getEditor={()=>undefined}
   selects={picks} onSelect={vi.fn()}/>);
  expect(screen.queryByRole("button",{name:"Назначить себя"})).not.toBeInTheDocument();
 });

 it("allows manager reassignment using only tasks.assign_manager, without staff assignment rights", () => {
  const managerOnly=employee("manager-only","custom",["tasks.assign_manager"]);
  const previouslyAssigned={...task,manager_id:"manager",manager:profiles[0]} as Task;
  const picks=sidebarSelects(previouslyAssigned,managerOnly,profiles,[]);
  expect(picks.manager_id.editable).toBe(true);
  expect(picks.manager_id.options.some(x=>x.value==="head")).toBe(true);
  expect(picks.creator_id.editable).toBe(false);
  expect(picks.stylist_id.editable).toBe(false);
  expect(picks.designer_id.editable).toBe(false);
  expect(picks.manager_id.value).toBe("manager");
 });
 it("requires the separate add-manager right for the second slot, not staff assignment",()=>{
  const authorized=employee("helper","custom",["tasks.add_manager"]);
  const picks=sidebarSelects(task,authorized,profiles,[]);
  expect(picks.manager_id.editable).toBe(false);
  expect(picks.secondary_manager_id.editable).toBe(true);
  expect(picks.secondary_manager_id.options.some(x=>x.value===task.created_by)).toBe(false);
  expect(picks.secondary_manager_id.options.some(x=>x.value==="head")).toBe(true);

  const without=sidebarSelects(task,employee("other","custom",["tasks.assign_manager"]),profiles,[]);
  expect(without.manager_id.editable).toBe(true);
  expect(without.secondary_manager_id.editable).toBe(false);
 });
 it("prevents duplicate assignments and permits removing the second manager",()=>{
  const assigned={...task,secondary_manager_id:"head",secondary_manager:profiles[5]} as Task;
  const allowed=sidebarSelects(assigned,profiles[5]!,profiles,[]);
  expect(allowed.manager_id.options.some(x=>x.value==="head")).toBe(false);
  expect(allowed.secondary_manager_id.options.some(x=>x.value==="manager")).toBe(false);
  expect(allowed.secondary_manager_id.options.some(x=>x.value==="")).toBe(true);
  expect(allowed.secondary_manager_id.value).toBe("head");
  const closed=sidebarSelects({...assigned,status:"completed"} as Task,profiles[5]!,profiles,[]);
  expect(closed.secondary_manager_id.editable).toBe(false);
 });

 it("restricts priority and employee selectors to independent role grants",()=>{
  const fine=employee("fine","custom",["tasks.edit_priority","tasks.assign_designer"]);
  const picks=sidebarSelects(task,fine,profiles,["update","assign"]);
  expect(picks.priority.editable).toBe(true);
  expect(picks.designer_id.editable).toBe(true);
  expect(picks.creator_id.editable).toBe(false);
  expect(picks.stylist_id.editable).toBe(false);
  expect(picks.manager_id.editable).toBe(false);
 });
 it("does not offer manager reassignment without tasks.assign_manager, preserving the original author", () => {
  const me=profiles[0]!;
  const picks=sidebarSelects(task,me,profiles,["update"]);
  expect(picks.manager_id.value).toBe(task.created_by);
  expect(picks.manager_id.editable).toBe(false);
  expect(picks.priority.editable).toBe(true);
 });

 it("stops manager assignment and other dropdown assignments for closed tasks", () => {
  const closed={...task,status:"completed"} as Task;
  const picks=sidebarSelects(closed,profiles[5]!,profiles,["change_status"]);
  expect(picks.status.editable).toBe(true);
  expect(picks.manager_id.editable).toBe(false);
  expect(picks.secondary_manager_id.editable).toBe(false);
  expect(picks.creator_id.editable).toBe(false);
  expect(picks.stylist_id.editable).toBe(false);
  expect(picks.designer_id.editable).toBe(false);
 });
 it("groups both managers in one field and opens a single management menu",()=>{
  const leader=profiles[5]!;
  const first=profiles[0]!;
  const second=profiles[5]!;
  const assigned={...task,manager_id:first.id,manager:first,
   secondary_manager_id:second.id,secondary_manager:second} as Task;
  const choices=sidebarSelects(assigned,leader,profiles,[]);
  const onSelect=vi.fn();
  render(<TaskDetailsPanel task={assigned} getEditor={()=>undefined}
   selects={choices} onSelect={onSelect}/>);
  const trigger=screen.getByRole("button",{name:"Изменить менеджеров"});
  expect(trigger).toBeInTheDocument();
  expect(trigger).toHaveTextContent(first.full_name ?? "");
  expect(trigger).toHaveTextContent(second.full_name ?? "");
  expect(screen.queryByRole("combobox",{name:/Менеджер/})).not.toBeInTheDocument();
  fireEvent.click(trigger);
  expect(screen.getByRole("button",{name:"Изменить: Основной менеджер"})).toBeInTheDocument();
  expect(screen.getByRole("button",{name:"Изменить: Дополнительный менеджер"})).toBeInTheDocument();
 });
 it("adds or removes the optional second manager with its separate permission",()=>{
  const leader=profiles[5]!;
  const onSelect=vi.fn();
  const choices=sidebarSelects(task,leader,profiles,[]);
  const view=render(<TaskDetailsPanel task={task} getEditor={()=>undefined}
   selects={choices} onSelect={onSelect}/>);
  const trigger=screen.getByRole("button",{name:"Изменить менеджеров"});
  expect(trigger).toHaveTextContent("manager");
  expect(trigger).not.toHaveTextContent("Добавить менеджера");
  fireEvent.click(trigger);
  fireEvent.click(screen.getByRole("button",{name:"Изменить: Дополнительный менеджер"}));
  fireEvent.click(screen.getByRole("button",{name:"Выбрать: head"}));
  expect(onSelect).toHaveBeenLastCalledWith("secondary_manager_id","head");
  const assigned={...task,secondary_manager_id:"head",secondary_manager:leader} as Task;
  view.rerender(<TaskDetailsPanel task={assigned} getEditor={()=>undefined}
   selects={sidebarSelects(assigned,leader,profiles,[])} onSelect={onSelect}/>);
  fireEvent.click(screen.getByRole("button",{name:"Изменить менеджеров"}));
  fireEvent.click(screen.getByRole("button",{name:"Изменить: Дополнительный менеджер"}));
  fireEvent.click(screen.getByRole("button",{name:"Убрать второго менеджера"}));
  expect(onSelect).toHaveBeenLastCalledWith("secondary_manager_id","");
 });
 it("keeps primary-manager permission independent of the optional second manager",()=>{
  const primaryOnly=employee("primary-only","custom",["tasks.assign_manager"]);
  const onSelect=vi.fn();
  render(<TaskDetailsPanel task={task} getEditor={()=>undefined}
   selects={sidebarSelects(task,primaryOnly,profiles,[])} onSelect={onSelect}/>);
  fireEvent.click(screen.getByRole("button",{name:"Изменить менеджеров"}));
  expect(screen.getByRole("button",{name:"Изменить: Дополнительный менеджер"})).toBeDisabled();
  fireEvent.click(screen.getByRole("button",{name:"Изменить: Основной менеджер"}));
  fireEvent.click(screen.getByRole("button",{name:"Выбрать: head"}));
  expect(onSelect).toHaveBeenCalledExactlyOnceWith("manager_id","head");
 });
 it("keeps optional-manager editing available without permission to change the primary",()=>{
  const secondaryOnly=employee("secondary-only","custom",["tasks.add_manager"]);
  const onSelect=vi.fn();
  render(<TaskDetailsPanel task={task} getEditor={()=>undefined}
   selects={sidebarSelects(task,secondaryOnly,profiles,[])} onSelect={onSelect}/>);
  fireEvent.click(screen.getByRole("button",{name:"Изменить менеджеров"}));
  expect(screen.getByRole("button",{name:"Изменить: Основной менеджер"})).toBeDisabled();
  fireEvent.click(screen.getByRole("button",{name:"Изменить: Дополнительный менеджер"}));
  fireEvent.change(screen.getByRole("textbox",{name:"Поиск менеджера"}),{
   target:{value:"hea"},
  });
  expect(screen.getByRole("button",{name:"Выбрать: head"})).toBeInTheDocument();
  expect(screen.queryByRole("button",{name:"Выбрать: manager"})).not.toBeInTheDocument();
  fireEvent.click(screen.getByRole("button",{name:"Выбрать: head"}));
  expect(onSelect).toHaveBeenCalledExactlyOnceWith("secondary_manager_id","head");
 });
 it("renders a single read-only manager field on closed tasks",()=>{
  const assigned={...task,status:"completed",secondary_manager_id:"head",
   secondary_manager:profiles[5]} as Task;
  render(<TaskDetailsPanel task={assigned} getEditor={()=>undefined}
   selects={sidebarSelects(assigned,profiles[5]!,profiles,[])} onSelect={vi.fn()}/>);
  expect(screen.getByLabelText("Назначенные менеджеры")).toHaveTextContent("manager");
  expect(screen.getByLabelText("Назначенные менеджеры")).toHaveTextContent("head");
  expect(screen.queryByRole("button",{name:"Изменить менеджеров"})).not.toBeInTheDocument();
 });

});
