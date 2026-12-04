import { describe, expect, it } from "vitest";
import { archiveKanbanExecutor, taskKanbanExecutor } from "@/lib/kanban-executor";
import type { Task, Profile } from "@/lib/types";
import type { PhaseArchiveSummary } from "@/lib/api";
import type { WorkflowColumnId } from "@/lib/workflow-columns";

const names = new Map([
  ["stylist-1", "Анна Стилист"],
  ["creator-1", "Иван Креатор"],
  ["designer-1", "Мария Дизайнер"],
  ["manager-1", "Алексей Менеджер"],
  ["initiator-1", "Светлана Инициатор"],
  ["canceller-1", "Елена Руководитель"],
]);

const task = {
  id: "task-1",
  number: 21,
  status: "in_progress",
  stylist_id: "stylist-1",
  creator_id: "creator-1",
  designer_id: "designer-1",
  manager_id: "manager-1",
  created_by: "initiator-1",
  category: { route: "testing" },
} as Task;

const archive = (phase: PhaseArchiveSummary["phase"], assignee_id: string | null) => ({
  phase,
  assignee_id,
} as PhaseArchiveSummary);

describe("Kanban executor matches the workflow column", () => {
  it.each([
    ["styling.queue", "Стилист", "Анна Стилист"],
    ["styling.active", "Стилист", "Анна Стилист"],
    ["manager.styling", "Стилист", "Анна Стилист"],
    ["creator.active", "AI-креатор", "Иван Креатор"],
    ["creator.review", "AI-креатор", "Иван Креатор"],
    ["manager.creator", "AI-креатор", "Иван Креатор"],
    ["design.queue", "Дизайнер", "Мария Дизайнер"],
    ["design.review", "Дизайнер", "Мария Дизайнер"],
    ["manager.design", "Дизайнер", "Мария Дизайнер"],
    ["testing.queue", "Тестировщик", "Алексей Менеджер"],
    ["testing.active", "Тестировщик", "Алексей Менеджер"],
    ["manager.testing", "Тестировщик", "Алексей Менеджер"],
  ] as [WorkflowColumnId,string,string][])(
    "%s: %s",
    (column,label,name) => {
      expect(taskKanbanExecutor(column,task,names)).toEqual({label,name});
    },
  );

  it.each([
    ["styling.done","styling","Стилист","Анна Стилист","stylist-1"],
    ["creator.done","creator","AI-креатор","Иван Креатор","creator-1"],
    ["design.done","design","Дизайнер","Мария Дизайнер","designer-1"],
    ["testing.done","testing","Тестировщик","Алексей Менеджер","manager-1"],
  ] as [WorkflowColumnId,PhaseArchiveSummary["phase"],string,string,string][])(
    "%s uses its saved snapshot assignee",
    (column,phase,label,name,id) => {
      expect(archiveKanbanExecutor(column,archive(phase,id),names))
        .toEqual({label,name});
    },
  );

  it("does not substitute the AI creator when another stage is unassigned", () => {
    expect(taskKanbanExecutor("styling.queue",{...task,stylist_id:null,stylist:null},names))
      .toEqual({label:"Стилист",name:"Не назначен"});
    expect(archiveKanbanExecutor("design.done",archive("design",null),names))
      .toEqual({label:"Дизайнер",name:"Не назначен"});
  });

  it("uses the initiator if a testing task has no separate manager", () => {
    const item = {...task,manager_id:null,manager:null};
    expect(taskKanbanExecutor("testing.active",item,names))
      .toEqual({label:"Тестировщик",name:"Светлана Инициатор"});
  });

  it("keeps shared intake on creator and resolves completed work by route", () => {
    expect(taskKanbanExecutor("intake.todo",task,names).label).toBe("AI-креатор");
    expect(taskKanbanExecutor("global.completed",{...task,status:"completed"},names))
      .toEqual({label:"Менеджер",name:"Алексей Менеджер"});
    expect(taskKanbanExecutor("global.completed",{
      ...task,status:"completed",category:{...task.category!,route:"design"},
    },names)).toEqual({label:"Дизайнер",name:"Мария Дизайнер"});
  });

  it("uses the actual cancellation actor, never the previous worker", () => {
    expect(taskKanbanExecutor("global.cancelled",{
      ...task,status:"cancelled",cancelled_by:"canceller-1",
    },names)).toEqual({label:"Отменил",name:"Елена Руководитель"});
  });

  it("does not attribute an older cancellation to the current worker", () => {
    expect(taskKanbanExecutor("global.cancelled",{
      ...task,status:"cancelled",cancelled_by:null,
    },names)).toEqual({label:"Отменил",name:"Неизвестно"});
  });

  it("uses the embedded cancellation actor when staff list is restricted", () => {
    const person={id:"canceller-1",full_name:"Сотрудник, отменивший заявку"} as Profile;
    expect(taskKanbanExecutor("global.cancelled",{
      ...task,status:"cancelled",cancelled_by:person.id,cancelled_by_profile:person,
    },new Map())).toEqual({label:"Отменил",name:"Сотрудник, отменивший заявку"});
  });

  it("keeps a testing-stage card labelled Тестировщик before completion", () => {
    expect(taskKanbanExecutor("testing.active",{...task,status:"testing"},names))
      .toEqual({label:"Тестировщик",name:"Алексей Менеджер"});
  });

  it("uses embedded profile names when names list is unavailable", () => {
    const creator = {id:"creator-1",full_name:"Автор из заявки"} as Profile;
    expect(taskKanbanExecutor("creator.active",{...task,creator},new Map()))
      .toEqual({label:"AI-креатор",name:"Автор из заявки"});
  });
});
