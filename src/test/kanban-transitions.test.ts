import { describe, expect, it } from "vitest";
import { planKanbanTransition } from "@/lib/kanban-transition";
import { TASK_STATUSES, type Profile, type Task, type TaskStatus } from "@/lib/types";

const user = (permissions: string[]): Profile => ({
  id: "user-1", role: "creator", active: true, full_name: "Creator",
  telegram: "", permissions,
});

const task = (status: TaskStatus, extras: Partial<Task> = {}): Task => ({
  id: "task-1", number: 1, status, created_by: "user-1",
  creator_id: "user-1", stylist_id: null, designer_id: null, current_cycle: 0,
  category_id: "cat-1", ld_article: "LD",
  category: { id: "cat-1", name: "Photo", description: null, instructions: null, deadline_days: 1, route: "testing", active: true },
  ...extras,
} as Task);

describe("Manual intake transition in task Details", () => {
  const newTask = () => task("to_do", { creator_id: null });

  it("allows claiming To Do directly into In Progress", () => {
    expect(planKanbanTransition(newTask(), "in_progress", user(["tasks.claim"])))
      .toEqual({ action: "claim", immediate: true });
  });

  it("allows the already assigned creator to start explicitly, without assigning another person",()=>{
    const assigned=task("to_do",{creator_id:"user-1"});
    expect(planKanbanTransition(assigned,"in_progress",user(["tasks.claim"])))
     .toEqual({action:"claim",immediate:true});
    const someoneElse=task("to_do",{creator_id:"other-user"});
    expect(planKanbanTransition(someoneElse,"in_progress",user(["tasks.claim"])))
     .toBeNull();
  });

  it("never treats manager assignment as a status-change operation",()=>{
    const manager=user(["tasks.assign"]);
    expect(planKanbanTransition(task("to_do",{creator_id:null}),"in_progress",manager))
     .toBeNull();
    expect(planKanbanTransition(task("to_do",{creator_id:"user-1"}),"in_progress",manager))
     .toBeNull();
  });

  it("allows claiming To Do directly into Stylist when both permissions are granted", () => {
    expect(planKanbanTransition(newTask(), "stylist", user(["tasks.claim", "styling.request"])))
      .toEqual({ action: "set_stylist", immediate: true });
  });

  it("requires both claim and styling permission for an unassigned task", () => {
    expect(planKanbanTransition(newTask(), "stylist", user(["tasks.claim"]))).toBeNull();
    expect(planKanbanTransition(newTask(), "stylist", user(["styling.request"]))).toBeNull();
  });

  it("allows the assigned creator to request styling without another claim", () => {
    expect(planKanbanTransition(task("to_do"), "stylist", user(["styling.request"])))
      .toEqual({ action: "set_stylist", immediate: true });
  });

  it("blocks unauthorized creators and requests after the first cycle", () => {
    expect(planKanbanTransition(task("to_do", { creator_id: "other-user" }), "stylist",
      user(["tasks.claim", "styling.request"]))).toBeNull();
    expect(planKanbanTransition(task("to_do", { current_cycle: 1 }), "stylist",
      user(["styling.request"]))).toBeNull();
  });
});

describe("permission to change any task status", () => {
  const power = user(["tasks.status_override"]);

  it("allows status override except rework states, which require an image-review rejection", () => {
    for (const source of TASK_STATUSES) {
      for (const destination of TASK_STATUSES) {
        const plan = planKanbanTransition(task(source), destination, power);
        if (source === destination || destination==="rework" || destination==="design_rework")
          expect(plan).toBeNull();
        else expect(plan).toEqual({
          action: "change_status",
          immediate: destination !== "cancelled" && source !== "review" && destination !== "ready",
        });
      }
    }
  });

  it("always opens a reason modal for cancellation, even for supervisors",()=>{
    for(const source of TASK_STATUSES){
      if(source==="cancelled")continue;
      expect(planKanbanTransition(task(source),"cancelled",power))
       .toEqual({action:"change_status",immediate:false});
    }
    expect(planKanbanTransition(task("to_do"),"cancelled",
     user(["tasks.cancel_all"]))).toEqual({action:"cancel",immediate:false});
  });

  it("opens the review status override form if the stylist has not checked", () => {
    const pending=task("review", {current_cycle:2,stylist_reviewed_cycle:null});
    const verified=task("review", {current_cycle:2,stylist_reviewed_cycle:2});
    expect(planKanbanTransition(pending,"ready",power)).toEqual({action:"change_status",immediate:false});
    expect(planKanbanTransition(pending,"rework",power)).toBeNull();
    expect(planKanbanTransition(task("in_progress"),"ready",power)).toEqual({action:"change_status",immediate:false});
    expect(planKanbanTransition(task("in_progress"),"rework",power)).toBeNull();
    expect(planKanbanTransition(verified,"ready",power)).toEqual({action:"change_status",immediate:true});
    expect(planKanbanTransition(verified,"rework",power)).toBeNull();
    expect(planKanbanTransition(verified,"design_rework",power)).toBeNull();
    expect(planKanbanTransition(task("design_review"),"design_rework",power))
      .toBeNull();
  });

  it("does not give the same right to a role with workflow.override alone", () => {
    const standard = user(["workflow.override"]);
    expect(planKanbanTransition(task("completed"), "to_do", standard)).toBeNull();
    expect(planKanbanTransition(task("cancelled"), "review", standard)).toBeNull();
  });

  it("does not allow overrides by inactive or pending accounts", () => {
    expect(planKanbanTransition(task("completed"), "to_do",
      { ...power, active: false })).toBeNull();
    expect(planKanbanTransition(task("completed"), "to_do",
      { ...power, role: "pending" })).toBeNull();
  });

  it("allows rejection only during the matching review, even for Superuser",()=>{
    const admin={...user(["*"]),role:"superuser"};
    expect(planKanbanTransition(task("review",{current_cycle:2,stylist_reviewed_cycle:2}),"rework",admin))
      .toEqual({action:"reject_ai",immediate:false});
    expect(planKanbanTransition(task("design_review"),"design_rework",admin))
      .toEqual({action:"reject_design",immediate:false});
    expect(planKanbanTransition(task("to_do"),"rework",admin)).toBeNull();
    expect(planKanbanTransition(task("design"),"design_rework",admin)).toBeNull();
    expect(planKanbanTransition(task("review"),"design_rework",admin)).toBeNull();
    expect(planKanbanTransition(task("design_review"),"rework",admin)).toBeNull();
  });

  it("keeps Superuser access to all targets", () => {
    expect(planKanbanTransition(task("cancelled"), "completed",
      { ...user(["*"]), role: "superuser" })).toEqual({ action: "change_status", immediate: true });
  });
});

describe("Manual task status selector permission checks", () => {
  it("allows an assigned creator to submit AI images to review", () => {
    expect(planKanbanTransition(task("in_progress"), "review", user(["ai.submit"])))
      .toEqual({ action: "submit_ai", immediate: true });
  });

  it("prefers normal submission, stylist completion and cancellation over a manual override",()=>{
    const stylist={...user(["styling.finish","tasks.status_override"]),role:"stylist"};
    const assigned=task("stylist",{stylist_id:stylist.id,workflow_stage_id:"styling.active"});
    expect(planKanbanTransition(assigned,"in_progress",stylist))
     .toEqual({action:"finish_stylist",immediate:true});
    expect(planKanbanTransition(task("in_progress"),"review",user(["ai.submit","tasks.status_override"])))
     .toEqual({action:"submit_ai",immediate:true});
    expect(planKanbanTransition(task("in_progress"),"cancelled",user(["tasks.cancel_all","tasks.status_override"])))
     .toEqual({action:"cancel",immediate:false});
    // A genuine exceptional move still requires the separate override.
    expect(planKanbanTransition(assigned,"in_progress",{...stylist,permissions:["tasks.status_override"]}))
     .toEqual({action:"change_status",immediate:true});
  });

  it("does not change status without the needed permission", () => {
    expect(planKanbanTransition(task("in_progress"), "review", user([]))).toBeNull();
  });

  it("keeps workflow-only transitions illegal", () => {
    expect(planKanbanTransition(task("to_do", { creator_id: null }), "completed", user(["tasks.claim"]))).toBeNull();
  });

  it("completes testing immediately without a confirmation form", () => {
    const testing=task("testing");
    expect(planKanbanTransition(testing, "completed", user(["testing.finish"])))
      .toEqual({ action: "finish_test", immediate: true });
    expect(planKanbanTransition(testing, "completed", user([]))).toBeNull();
    // When both permissions exist, use the real transition that records test
    // results instead of a manual status override.
    expect(planKanbanTransition(testing, "completed",
      user(["testing.finish","tasks.status_override"])))
      .toEqual({ action: "finish_test", immediate: true });
  });

  it("routes dual-approved AI to Ready even when the category requires design", () => {
    const design = task("review", {
      category: { ...task("review").category!, route: "design" },
      current_cycle: 3, stylist_reviewed_cycle: 3,
    });
    expect(planKanbanTransition(design, "ready", user(["ai.approve"])))
      .toEqual({ action: "approve_ai", immediate: true });
    expect(planKanbanTransition(design, "design", user(["ai.approve"]))).toBeNull();
  });

  it("prefers the audited approval command over manual override after both checks",()=>{
    const both=task("review",{current_cycle:5,stylist_reviewed_cycle:5,
      category:{...task("review").category!,route:"design"}});
    const manager=user(["ai.approve","tasks.status_override"]);
    expect(planKanbanTransition(both,"ready",manager))
      .toEqual({action:"approve_ai",immediate:true});
  });

  it("moves to Ready directly even without stylist verification", () => {
    const design = task("review", {
      category: { ...task("review").category!, route: "design" },
      current_cycle: 3, stylist_reviewed_cycle: null,
    });
    expect(planKanbanTransition(design, "ready", user(["ai.approve"])))
      .toEqual({ action: "approve_ai", immediate: true });
    expect(planKanbanTransition(design, "design", user(["ai.approve"]))).toBeNull();
    expect(planKanbanTransition(design, "ready", user([]))).toBeNull();
    expect(planKanbanTransition(design, "ready",
      user(["ai.approve", "tasks.status_override"])))
      .toEqual({ action: "approve_ai", immediate: true });
  });

  it("lets an authorized designer start from Ready on design-route tasks", () => {
    const designReady = task("ready", {
      designer_id: null,
      category: { ...task("ready").category!, route: "design" },
    });
    const designer = user(["design.claim", "design.submit"]);
    expect(planKanbanTransition(designReady, "design", designer))
      .toEqual({ action: "claim_design", immediate: true });
    expect(planKanbanTransition(designReady, "design", user(["design.claim"]))).toBeNull();
    expect(planKanbanTransition(designReady, "design", user(["design.submit"]))).toBeNull();
    expect(planKanbanTransition({ ...designReady, designer_id:"someone" }, "design", designer)).toBeNull();
    expect(planKanbanTransition({ ...designReady, designer_id:"user-1" }, "design", designer))
      .toEqual({action:"claim_design",immediate:true});
    expect(planKanbanTransition(task("ready"), "design", designer)).toBeNull();
  });

  it("rejects AI only from its review stage with the relevant permission",()=>{
    const reviewer=user(["ai.reject"]);
    expect(planKanbanTransition(task("review"),"rework",reviewer))
      .toEqual({action:"reject_ai",immediate:false});
    expect(planKanbanTransition(task("in_progress"),"rework",reviewer)).toBeNull();
    expect(planKanbanTransition(task("review"),"rework",user([]))).toBeNull();
  });
  it("approves AI directly for manager regardless of the stylist check", () => {
    expect(planKanbanTransition(task("review", { current_cycle: 3, stylist_reviewed_cycle: 3 }), "ready", user(["ai.approve"])))
      .toEqual({ action: "approve_ai", immediate: true });
    expect(planKanbanTransition(task("review", { current_cycle: 3, stylist_reviewed_cycle: 2, stylist_stage_passed: true }), "ready", user(["ai.approve"])))
      .toEqual({ action: "approve_ai", immediate: true });
  });

  it("never moves a closed request", () => {
    expect(planKanbanTransition(task("completed"), "in_progress", user(["workflow.override"]))).toBeNull();
  });
});

describe("Manual design-review status choices",()=>{
 const manager=user(["design.approve","design.reject"]);
 const maker=user(["design.submit"]);
 it("uses approval for design_review to completed and a reason dialog for design rejection",()=>{
  expect(planKanbanTransition(task("design_review"),"completed",manager))
   .toEqual({action:"approve_design",immediate:true});
  expect(planKanbanTransition(task("design_review"),"design_rework",manager))
   .toEqual({action:"reject_design",immediate:false});
 });
 it("uses real design approvals and selected-photo rework for Superuser",()=>{
  const admin={...user(["*"]),role:"superuser"};
  expect(planKanbanTransition(task("design_review"),"completed",admin))
   .toEqual({action:"approve_design",immediate:true});
  expect(planKanbanTransition(task("design_review"),"design_rework",admin))
   .toEqual({action:"reject_design",immediate:false});
  expect(planKanbanTransition(task("design",{designer_id:"user-1"}),"design_review",admin))
   .toEqual({action:"submit_design",immediate:true});
  expect(planKanbanTransition(task("design_rework",{designer_id:"user-1"}),"design_review",admin))
   .toEqual({action:"submit_design",immediate:true});
  // Unusual jumps remain a deliberate manual status override.
  expect(planKanbanTransition(task("design_review"),"testing",admin))
   .toEqual({action:"change_status",immediate:true});
 });
 it("prefers proper design commands for custom reviewers with status override",()=>{
  const custom=user(["tasks.status_override","design.approve","design.reject"]);
  expect(planKanbanTransition(task("design_review"),"completed",custom))
   .toEqual({action:"approve_design",immediate:true});
  expect(planKanbanTransition(task("design_review"),"design_rework",custom))
   .toEqual({action:"reject_design",immediate:false});
 });
 it("returns a revised design to review via the authorized designer",()=>{
  expect(planKanbanTransition(task("design_rework",{designer_id:"user-1"}),"design_review",maker))
   .toEqual({action:"submit_design",immediate:true});
 });
});
