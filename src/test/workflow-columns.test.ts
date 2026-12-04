import {describe,expect,it} from "vitest";
import {WORKFLOW_COLUMNS,WORKFLOW_COLUMN_IDS,WORKFLOW_COLUMN_DOT_COLORS,DEFAULT_WORKFLOW_COLUMNS,liveColumnsForTask,workflowStageForTask,workflowStageLabel,archiveColumnForPhase,aggregateColumnForPhase,aggregateTaskStage,columnsForRole,normalizeWorkflowColumns,columnDropStatus,AGGREGATE_DROP_DESTINATIONS,archivesForColumn,tasksForWorkflowColumn,workflowColumnTitleForRole,visibleWorkflowColumns,frozenArchiveRows,mainStatusForTask,mainStatusForStage,MAIN_STATUS_LABELS,MAIN_STATUS_STAGES,MAIN_STATUS_SUMMARY,statusOptionsByMainStatus} from "@/lib/workflow-columns";
import type {Task,TaskStatus} from "@/lib/types";
const task=(status:TaskStatus,patch:Partial<Task>={}):Task=>({
 status,category:{route:"testing"},stylist_id:null,creator_id:null,designer_id:null,...patch,
} as Task);
describe("Personal workflow column catalog",()=>{
 it("uses only centrally defined LD LATTE tokens for all 20 column indicators",()=>{
  const expected={
   "intake.todo":"var(--muted-foreground)",
   "manager.styling":"var(--primary)",
   "styling.queue":"var(--accent-border)",
   "styling.active":"var(--primary-hover)",
   "styling.done":"var(--tone-success)",
   "manager.creator":"var(--tone-info)",
   "creator.active":"var(--tone-info)",
   "creator.review":"var(--tone-warn)",
   "creator.done":"var(--tone-success)",
   "manager.design":"var(--primary)",
   "design.queue":"var(--accent-border)",
   "design.active":"var(--primary-active)",
   "design.review":"var(--tone-warn)",
   "design.done":"var(--tone-success)",
   "manager.testing":"var(--text-secondary)",
   "testing.queue":"var(--muted-foreground)",
   "testing.active":"var(--tone-info)",
   "testing.done":"var(--tone-success)",
   "global.completed":"var(--tone-success)",
   "global.cancelled":"var(--tone-danger)",
  } as const;
  expect(Object.keys(expected)).toEqual([...WORKFLOW_COLUMN_IDS]);
  expect(WORKFLOW_COLUMN_DOT_COLORS).toEqual(expected);
  for(const id of WORKFLOW_COLUMN_IDS)
   expect(WORKFLOW_COLUMN_DOT_COLORS[id]).toMatch(/^var\\(--[a-z-]+\\)$/);
 });

 it("keeps each column's indicator identical for all roles and custom configurations",()=>{
  const canonical=Object.fromEntries(WORKFLOW_COLUMN_IDS.map(id=>[id,WORKFLOW_COLUMN_DOT_COLORS[id]]));
  for(const [role,configured] of Object.entries(DEFAULT_WORKFLOW_COLUMNS)){
   const roleColumns=columnsForRole(role,configured);
   for(const id of roleColumns){
    const roleSpecificTitle=workflowColumnTitleForRole(id,role);
    expect(roleSpecificTitle).toBeTruthy();
    expect(WORKFLOW_COLUMN_DOT_COLORS[id]).toBe(canonical[id]);
   }
  }
  const customized=["testing.active","styling.done","intake.todo","manager.design","creator.review"];
  for(const id of columnsForRole("custom_operator",customized))
   expect(WORKFLOW_COLUMN_DOT_COLORS[id]).toBe(canonical[id]);
  // The shared intake alias used by stylists must NOT change its color.
  expect(workflowColumnTitleForRole("intake.todo","stylist"))
   .not.toBe(workflowColumnTitleForRole("intake.todo","creator"));
  expect(WORKFLOW_COLUMN_DOT_COLORS["intake.todo"]).toBe(canonical["intake.todo"]);
 });

  it("renders Черновик only for the stylist's FIRST shared intake column",()=>{
    expect(workflowColumnTitleForRole("intake.todo","stylist")).toBe("Черновик");
    expect(workflowColumnTitleForRole("styling.queue","stylist")).toBe("К выполнению");
    for(const role of ["superuser","production_head","sales_head","sales_manager","creator","designer"]){
      expect(workflowColumnTitleForRole("intake.todo",role)).toBe("К выполнению");
      expect(workflowColumnTitleForRole("styling.queue",role)).toBe("К выполнению");
    }
    expect(workflowColumnTitleForRole("design.queue","stylist")).toBe("К выполнению");
    expect(workflowColumnTitleForRole("styling.active","stylist")).toBe("В работе");
    expect(WORKFLOW_COLUMNS.find(column=>column.id==="intake.todo")?.title).toBe("К выполнению");
    expect(WORKFLOW_COLUMNS.find(column=>column.id==="styling.queue")?.title).toBe("К выполнению");
  });

 it("maps every live Kanban stage into exactly one of nine main statuses",()=>{
  const mains=Object.keys(MAIN_STATUS_LABELS);
  expect(mains).toEqual(["to_do","styling","creator_work","creator_review",
   "design_work","design_review","testing_work","completed","cancelled"]);
  const live=Object.values(MAIN_STATUS_STAGES).flat();
  expect(new Set(live).size).toBe(12);
  for(const stage of live)expect(mainStatusForStage(stage)).toBeDefined();
  for(const phase of ["styling.done","creator.done","design.done","testing.done"])
   expect(()=>mainStatusForStage(phase as typeof WORKFLOW_COLUMN_IDS[number])).toThrow();
 });
 it("routes exactly the requested main groups to the four summary columns",()=>{
  expect(MAIN_STATUS_SUMMARY).toEqual({
   styling:"manager.styling",creator_work:"manager.creator",
   creator_review:"manager.creator",design_work:"manager.design",
   design_review:"manager.design",testing_work:"manager.testing",
  });
  const cases=[
   [task("stylist"),"manager.styling"],
   [task("stylist",{stylist_id:"stylist"}),"manager.styling"],
   [task("in_progress"),"manager.creator"],
   [task("review"),"manager.creator"],
   [task("rework"),"manager.creator"],
   [task("ready",{category:{route:"design"} as NonNullable<Task["category"]>}),"manager.design"],
   [task("design"),"manager.design"],
   [task("design_review"),"manager.design"],
   [task("design_rework"),"manager.design"],
   [task("ready"),"manager.testing"],
   [task("testing"),"manager.testing"],
  ] as const;
  for(const [item,expected] of cases){
   const aggregate=liveColumnsForTask(item).filter(stage=>stage.startsWith("manager."));
   expect(aggregate).toEqual([expected]);
  }
  expect(liveColumnsForTask(task("completed"))).toEqual(["global.completed"]);
  expect(liveColumnsForTask(task("cancelled"))).toEqual(["global.cancelled"]);
 });
 it("filters both review substates and excludes done snapshots",()=>{
  expect(mainStatusForTask(task("review"))).toBe("creator_review");
  expect(mainStatusForTask(task("rework"))).toBe("creator_review");
  expect(mainStatusForTask(task("design_review"))).toBe("design_review");
  expect(mainStatusForTask(task("design_rework"))).toBe("design_review");
  expect(visibleWorkflowColumns(["manager.creator","creator.review","creator.done"],"creator_review",true))
   .toEqual(["manager.creator","creator.review"]);
  expect(visibleWorkflowColumns(["manager.design","design.queue","design.active","design.review","design.done"],"design_work",true))
   .toEqual(["manager.design","design.queue","design.active"]);
 });
 it("groups current status choices into nine parents",()=>{
  const opts=[
   {value:"to_do"},{value:"styling.queue"},{value:"styling.active"},
   {value:"in_progress"},{value:"review"},{value:"ready"},
   {value:"testing"},{value:"design"},{value:"design_review"},
   {value:"completed"},{value:"cancelled"},
  ];
  const groups=statusOptionsByMainStatus(opts,task("to_do"));
  expect(groups.map(g=>g.main)).toEqual([
   "to_do","styling","creator_work","creator_review",
   "design_work","design_review","testing_work","completed","cancelled",
  ]);
  expect(groups.find(g=>g.main==="styling")?.options.map(o=>o.value))
   .toEqual(["styling.queue","styling.active"]);
 });
 it("gives every column a unique persistent ID",()=>{
  expect(WORKFLOW_COLUMN_IDS.length).toBe(20);
  expect(new Set(WORKFLOW_COLUMN_IDS).size).toBe(WORKFLOW_COLUMN_IDS.length);
  expect(WORKFLOW_COLUMNS.filter(c=>c.kind==="archive").map(c=>c.id))
   .toEqual(["styling.done","creator.done","design.done","testing.done"]);
 });
 it("places each read-only departmental summary directly before its own workflow stages",()=>{
  const ids=[...WORKFLOW_COLUMN_IDS];
  const expected=[
   "intake.todo",
   "manager.styling","styling.queue","styling.active","styling.done",
   "manager.creator","creator.active","creator.review","creator.done",
   "manager.design","design.queue","design.active","design.review","design.done",
   "manager.testing","testing.queue","testing.active","testing.done",
   "global.completed","global.cancelled",
  ];
  expect(ids).toEqual(expected);
  for(const [summary,prefix] of [
   ["manager.styling","styling"],
   ["manager.creator","creator"],
   ["manager.design","design"],
   ["manager.testing","testing"],
  ]){
   const i=ids.indexOf(summary as typeof ids[number]);
   expect(ids[i+1]?.startsWith(prefix+".")).toBe(true);
   // Role-specific subsets preserve the same relative order as the catalog.
   for(const role of ["superuser","production_head","sales_head","sales_manager","creator","stylist","designer"]){
    const configured=DEFAULT_WORKFLOW_COLUMNS[role]??[];
    const visible=columnsForRole(role,configured);
    const order=visible.map(id=>ids.indexOf(id));
    expect(order).toEqual([...order].sort((a,b)=>a-b));
   }
  }
 });
 it("gives each non-summary column a distinct canonical stage, including frozen Done",()=>{
  const cases:[Task, string][]=[
   [task("to_do"),"intake.todo"],
   [task("stylist"),"styling.queue"],
   [task("stylist",{stylist_id:"s"}),"styling.active"],
   [task("in_progress"),"creator.active"],
   [task("in_progress",{creator_id:"c"}),"creator.active"],
   [task("review"),"creator.review"],
   [task("rework"),"creator.review"],
   [task("ready",{category:{route:"design"} as NonNullable<Task["category"]>}),"design.queue"],
   [task("ready",{category:{route:"testing"} as NonNullable<Task["category"]>}),"testing.queue"],
   [task("design"),"design.active"],
   [task("design_review"),"design.review"],
   [task("design_rework"),"design.review"],
   [task("testing"),"testing.active"],
   [task("completed"),"global.completed"],
   [task("cancelled"),"global.cancelled"],
  ];
  for(const [item,id] of cases){
   expect(workflowStageForTask(item)).toBe(id);
   expect(liveColumnsForTask(item)).toContain(id);
  }
  expect(WORKFLOW_COLUMNS.filter(c=>c.kind!=="aggregate")).toHaveLength(16);
  expect(WORKFLOW_COLUMNS.filter(c=>c.kind==="archive").map(c=>c.id))
   .toEqual(["styling.done","creator.done","design.done","testing.done"]);
  expect(workflowStageLabel(task("ready",{category:{route:"design"} as NonNullable<Task["category"]>})))
   .toBe("Дизайн: К выполнению");
  expect(workflowStageLabel(task("ready"))).toBe("Тестирование: К тестированию");
  expect(workflowStageLabel(task("stylist",{stylist_id:"s"})))
   .toBe("Стилизация: В работе");
  expect(workflowStageForTask(task("to_do",{workflow_stage_id:"creator.active"}))).toBe("intake.todo");
 });
 it("preserves the stylist queue after assigning the stylist",()=>{
  const assigned=task("stylist",{stylist_id:"stylist-1",workflow_stage_id:"styling.queue"});
  expect(workflowStageForTask(assigned)).toBe("styling.queue");
  expect(liveColumnsForTask(assigned)).toEqual(["styling.queue","manager.styling"]);
  expect(workflowStageForTask({...assigned,workflow_stage_id:"styling.active"})).toBe("styling.active");
 });
 it("keeps new manager-created requests only in the shared manager/creator intake column",()=>{
  const fresh=task("to_do");
  const assigned=task("to_do",{creator_id:"creator-123"});
  for(const request of [fresh,assigned]){
   expect(liveColumnsForTask(request)).toEqual(["intake.todo"]);
   expect(tasksForWorkflowColumn([request],"intake.todo")).toEqual([request]);
   expect(tasksForWorkflowColumn([request],"manager.creator")).toEqual([]);
  }
  expect(DEFAULT_WORKFLOW_COLUMNS["creator"]).toContain("intake.todo");
  expect(DEFAULT_WORKFLOW_COLUMNS["sales_manager"]).toContain("intake.todo");
  expect(WORKFLOW_COLUMN_IDS).not.toContain("creator.queue");
  expect(visibleWorkflowColumns(["intake.todo","manager.creator"],"to_do"))
   .toEqual(["intake.todo"]);
 });
 it("moves a claimed request directly to creator work, without a personal pending column",()=>{
  const claimed=task("in_progress",{creator_id:"creator-123"});
  expect(liveColumnsForTask(claimed)).toEqual(["creator.active","manager.creator"]);
  expect(tasksForWorkflowColumn([claimed],"intake.todo")).toEqual([]);
  expect(tasksForWorkflowColumn([claimed],"creator.active")).toEqual([claimed]);
  expect(aggregateTaskStage(claimed,"manager.creator")).toBe("В работе");
 });
 it("sends unassigned work from a finished stylist directly to creator В работе",()=>{
  const unassigned=task("in_progress");
  expect(workflowStageForTask(unassigned)).toBe("creator.active");
  expect(liveColumnsForTask(unassigned)).toEqual(["creator.active","manager.creator"]);
  expect(tasksForWorkflowColumn([unassigned],"intake.todo")).toEqual([]);
  expect(tasksForWorkflowColumn([unassigned],"creator.active")).toEqual([unassigned]);
  expect(visibleWorkflowColumns(["creator.active"],"creator_work")).toEqual(["creator.active"]);
 });
 it("shows the creator's AI review on the stylist board",()=>{
  expect(DEFAULT_WORKFLOW_COLUMNS["stylist"]).toContain("creator.review");
  expect(liveColumnsForTask(task("review"))).toContain("creator.review");
  expect(liveColumnsForTask(task("rework"))).toContain("creator.review");
 });
 it("separates styling and shared intake from assigned creator work",()=>{
  expect(liveColumnsForTask(task("stylist"))).toContain("styling.queue");
  expect(liveColumnsForTask(task("stylist",{stylist_id:"stylist"}))).toContain("styling.active");
  expect(liveColumnsForTask(task("in_progress"))).toContain("creator.active");
  expect(liveColumnsForTask(task("in_progress",{creator_id:"creator"}))).toContain("creator.active");
 });
 it("uses the category route for design vs manager testing",()=>{
  expect(liveColumnsForTask(task("ready",{category:{route:"testing"} as NonNullable<Task["category"]>})))
   .toEqual(["testing.queue","manager.testing"]);
  expect(liveColumnsForTask(task("ready",{category:{route:"design"} as NonNullable<Task["category"]>})))
   .toEqual(["design.queue","manager.design"]);
 });
 it("keeps creator, designer and stylist Done archives independent from global completion",()=>{
  expect(archiveColumnForPhase("styling")).toBe("styling.done");
  expect(archiveColumnForPhase("creator")).toBe("creator.done");
  expect(archiveColumnForPhase("design")).toBe("design.done");
  expect(archiveColumnForPhase("testing")).toBe("testing.done");
  expect(liveColumnsForTask(task("completed"))).toEqual(["global.completed"]);
 });
 it("keeps cancelled tasks in their own terminal column",()=>{
  expect(liveColumnsForTask(task("cancelled"))).toEqual(["global.cancelled"]);
 });
 it("places design rework in design checking, not the work-in-progress column",()=>{
  expect(tasksForWorkflowColumn([task("design_rework")],"design.review")).toHaveLength(1);
  expect(tasksForWorkflowColumn([task("design_rework")],"design.active")).toHaveLength(0);
 });
 it("maps every summary to the first personal column, not a later working stage",()=>{
  expect(AGGREGATE_DROP_DESTINATIONS).toEqual({
   "manager.styling":"styling.queue",
   "manager.creator":"creator.active",
   "manager.design":"design.queue",
   "manager.testing":"testing.queue",
  });
  for(const target of Object.values(AGGREGATE_DROP_DESTINATIONS))
   expect(WORKFLOW_COLUMNS.find(c=>c.id===target)?.kind).toBe("live");
 });
 it("maps summary drops to the first department stage while archives stay immutable",()=>{
  for(const col of ["styling.done","creator.done","design.done","testing.done"] as const)
   expect(columnDropStatus(col)).toBeNull();
  expect(columnDropStatus("manager.styling")).toBe("stylist");
  expect(columnDropStatus("manager.creator")).toBe("in_progress");
  expect(columnDropStatus("manager.design")).toBe("ready");
  expect(columnDropStatus("manager.testing")).toBe("ready");
  expect(columnDropStatus("styling.active")).toBe("stylist");
  expect(columnDropStatus("testing.active")).toBe("testing");
  expect(columnDropStatus("creator.review")).toBe("review");
 });
 it("stores completed phases only in their personal Done columns, not shared aggregates",()=>{
  const rows=[
   {phase:"styling" as const,run_id:"styling-1"},
   {phase:"creator" as const,run_id:"creator-1"},
   {phase:"design" as const,run_id:"design-1"},
   {phase:"testing" as const,run_id:"testing-1"},
  ];
  expect(archivesForColumn(rows,"styling.done").map(r=>r.run_id)).toEqual(["styling-1"]);
  expect(archivesForColumn(rows,"creator.done").map(r=>r.run_id)).toEqual(["creator-1"]);
  expect(archivesForColumn(rows,"design.done").map(r=>r.run_id)).toEqual(["design-1"]);
  expect(archivesForColumn(rows,"testing.done").map(r=>r.run_id)).toEqual(["testing-1"]);
  expect(archivesForColumn(rows,"manager.styling").map(r=>r.run_id)).toEqual([]);
  expect(archivesForColumn(rows,"manager.creator").map(r=>r.run_id)).toEqual([]);
  expect(archivesForColumn(rows,"manager.design").map(r=>r.run_id)).toEqual([]);
  expect(archivesForColumn(rows,"manager.testing").map(r=>r.run_id)).toEqual([]);
 });
 it("keeps active department work in its aggregate without adding a finished run",()=>{
  const current=task("review");
  const completed=[{phase:"creator" as const,run_id:"completed-creator-phase"}];
  expect(tasksForWorkflowColumn([current],"manager.creator")).toHaveLength(1);
  expect(archivesForColumn(completed,"manager.creator")).toEqual([]);
  expect(archivesForColumn(completed,"creator.done")).toHaveLength(1);
 });
 it("does not append events after snapshot capture even if the caller passes stale data",()=>{
  const rows=[
   {id:1,created_at:"2026-11-27T10:00:00Z",action:"finish_stylist"},
   {id:2,created_at:"2026-11-27T11:00:00Z",action:"approve_ai"},
   {id:3,created_at:"2026-11-27T09:00:00Z",action:"future-id"},
  ];
  expect(frozenArchiveRows(rows,"2026-11-27T10:30:00Z",1).map(r=>r["action"]))
   .toEqual(["finish_stylist"]);
 });
 it("filters completed and cancelled globally but retains personal Done archives",()=>{
  expect(visibleWorkflowColumns(["creator.done","global.completed","global.cancelled"])).toEqual(["creator.done"]);
  expect(visibleWorkflowColumns(["creator.done","global.completed","global.cancelled"],undefined,true))
   .toEqual(["creator.done","global.completed","global.cancelled"]);
 });
 it("provides each department's exact personal stages and a shared summary",()=>{
  const groups={
   styling:["styling.queue","styling.active","styling.done"],
   creator:["creator.active","creator.review","creator.done"],
   design:["design.queue","design.active","design.review","design.done"],
   testing:["testing.queue","testing.active","testing.done"],
  };
  for(const [group,expected] of Object.entries(groups)){
   const stageIds=WORKFLOW_COLUMNS.filter(c=>c.id.startsWith(group+".")).map(c=>c.id);
   expect(stageIds).toEqual(expected);
  }
  expect(WORKFLOW_COLUMNS.find(c=>c.id==="manager.styling")?.title).toBe("У стилиста");
  expect(WORKFLOW_COLUMNS.find(c=>c.id==="manager.creator")?.title).toBe("У креатора");
  expect(WORKFLOW_COLUMNS.find(c=>c.id==="testing.queue")?.title).toBe("К тестированию");
  expect(WORKFLOW_COLUMNS.find(c=>c.id==="manager.design")?.title).toBe("У дизайнера");
  expect(WORKFLOW_COLUMNS.find(c=>c.id==="manager.testing")?.title).toBe("У тестировщика");
  expect(aggregateColumnForPhase("testing")).toBe("manager.testing");
 });
 it("labels the live internal stage inside each summary",()=>{
  expect(aggregateTaskStage(task("stylist"),"manager.styling")).toBe("К выполнению");
  expect(aggregateTaskStage(task("stylist",{stylist_id:"worker"}),"manager.styling")).toBe("В работе");
  expect(aggregateTaskStage(task("in_progress"),"manager.creator")).toBe("В работе");
  expect(aggregateTaskStage(task("in_progress",{creator_id:"worker"}),"manager.creator")).toBe("В работе");
  expect(aggregateTaskStage(task("review"),"manager.creator")).toBeNull();
  expect(aggregateTaskStage(task("rework"),"manager.creator")).toBeNull();
  expect(aggregateTaskStage(task("ready",{category:{route:"design"} as NonNullable<Task["category"]>}),"manager.design"))
   .toBe("К выполнению");
  expect(aggregateTaskStage(task("design_review"),"manager.design")).toBeNull();
  expect(aggregateTaskStage(task("design_rework"),"manager.design")).toBeNull();
  expect(aggregateTaskStage(task("ready"),"manager.testing")).toBe("К тестированию");
  expect(aggregateTaskStage(task("testing"),"manager.testing")).toBe("В работе");
  expect(aggregateTaskStage(task("ready",{category:{route:"design"} as NonNullable<Task["category"]>}),"manager.testing"))
   .toBeNull();
 });
 it("does not duplicate colored review/rework badges in creator or designer summaries",()=>{
  // TaskCard renders the highlighted badge; the muted aggregate stage label
  // must not repeat the same text on creator/designer review cards.
  for(const [status,column] of [
   ["review","manager.creator"],["rework","manager.creator"],
   ["design_review","manager.design"],["design_rework","manager.design"],
  ] as const){
   expect(aggregateTaskStage(task(status),column)).toBeNull();
  }
  expect(aggregateTaskStage(task("in_progress"),"manager.creator")).toBe("В работе");
  expect(aggregateTaskStage(task("design"),"manager.design")).toBe("В работе");
 });
 it("assigns styling overview to the creator and testing work to managers",()=>{
  expect(DEFAULT_WORKFLOW_COLUMNS["creator"]).toContain("manager.styling");
  expect(DEFAULT_WORKFLOW_COLUMNS["creator"]).not.toContain("styling.queue");
  for(const role of ["sales_manager","sales_head"]){
   expect(DEFAULT_WORKFLOW_COLUMNS[role]).toEqual(
    expect.arrayContaining(["manager.testing","testing.queue","testing.active","testing.done"]));
  }
  expect(DEFAULT_WORKFLOW_COLUMNS["stylist"]).toEqual(
   expect.arrayContaining(["styling.queue","styling.active","styling.done","creator.review"]));
  expect(DEFAULT_WORKFLOW_COLUMNS).not.toHaveProperty("tester");
 });
 it("honors configured columns but never silently exposes missing role settings",()=>{
  expect(columnsForRole("stylist",undefined)).toEqual([]);
  expect(columnsForRole("superuser",[])).toEqual(WORKFLOW_COLUMN_IDS);
  expect(normalizeWorkflowColumns(["styling.done","bogus","creator.review","styling.done"]))
   .toEqual(["styling.done","creator.review"]);
 });
});
