import { describe, expect, it } from "vitest";
import { NONE, type Field } from "@/components/tasks/detail/command-dialog";
import { fieldsForTaskEditor, payloadForTaskEditor } from "@/lib/task-field-editor";
import type { Task } from "@/lib/types";

const task = {
  id: "task-1", ld_article: "LD-321", product_url: "https://example.com/item",
  description: "Снимки", priority: "Medium",
  creator_id: "creator-current", designer_id: "designer-current", stylist_id: null,
  status: "in_progress",
} as Task;
const fields: Field[] = [
  {name:"ld_article",label:"Артикул",type:"text",defaultValue:"LD-321"},
  {name:"product_url",label:"Ссылка на товар",type:"url",defaultValue:"https://example.com/item"},
  {name:"description",label:"Описание",type:"textarea",defaultValue:"Снимки"},
  {name:"priority",label:"Приоритет",type:"select",options:[{value:"Medium",label:"Medium"}],defaultValue:"Medium"},
];
const employees: Field[] = [
  {name:"creator_id",label:"Креатор",type:"select",options:[{value:"creator-current",label:"Никита"}]},
  {name:"stylist_id",label:"Стилист",type:"select",options:[{value:"stylist-new",label:"Стилист"}]},
  {name:"designer_id",label:"Дизайнер",type:"select",options:[{value:"designer-current",label:"Анна"}]},
];

describe("Per-field task editor", () => {
  it.each(["ld_article","product_url","description","priority"])("only shows %s in its editor", fieldName => {
    const result=fieldsForTaskEditor("update",fieldName,task,fields);
    expect(result).toHaveLength(1);
    expect(result[0]?.name).toBe(fieldName);
  });

  it("updates only the chosen task property", () => {
    expect(payloadForTaskEditor("update","ld_article",{ld_article:"LD-322"})).toEqual({ld_article:"LD-322"});
    expect(payloadForTaskEditor("update","priority",{priority:"High"})).toEqual({priority:"High"});
    expect(payloadForTaskEditor("update","description",{description:""})).toEqual({description:""});
  });

  it("separates creator and designer selectors and preselects their existing values", () => {
    expect(fieldsForTaskEditor("assign","creator_id",task,employees)).toEqual([
      {...employees[0],required:true,defaultValue:"creator-current"},
    ]);
    expect(fieldsForTaskEditor("assign","designer_id",task,employees)).toEqual([
      {...employees[2],required:true,defaultValue:"designer-current"},
    ]);
    expect(payloadForTaskEditor("assign","creator_id",{creator_id:"creator-new"}))
      .toEqual({creator_id:"creator-new"});
    expect(payloadForTaskEditor("assign","designer_id",{designer_id:"designer-new"}))
      .toEqual({designer_id:"designer-new"});
  });

  it("does not allow empty staff assignments", () => {
    expect(()=>payloadForTaskEditor("assign","creator_id",{creator_id:NONE})).toThrow("Выберите сотрудника");
  });

  it("only manager assignment may select a specific stylist", () => {
    const fields=fieldsForTaskEditor("assign","stylist_id",task,employees);
    expect(fields).toHaveLength(1);
    expect(fields[0]).toMatchObject({name:"stylist_id",required:true});
    expect(payloadForTaskEditor("assign","stylist_id",{stylist_id:"stylist-new"}))
      .toEqual({stylist_id:"stylist-new"});
    expect(payloadForTaskEditor("set_stylist","stylist_id",{stylist_id:"stylist-new"})).toBeNull();
  });

  it("opens a separate editor for start and completion dates", () => {
    const dates:Field[]=[
      {name:"started_at",label:"Дата начала работы",type:"datetime",defaultValue:"2026-11-17T14:00"},
      {name:"completed_at",label:"Дата завершения",type:"datetime",defaultValue:"2026-11-19T17:30"},
    ];
    expect(fieldsForTaskEditor("edit_dates","started_at",task,dates)).toEqual([dates[0]]);
    expect(fieldsForTaskEditor("edit_dates","completed_at",task,dates)).toEqual([dates[1]]);
    expect(fieldsForTaskEditor("edit_dates","priority",task,dates)).toEqual([]);
  });
  it("sends only the chosen date and allows clearing it without changing other fields", () => {
    expect(payloadForTaskEditor("edit_dates","started_at",{started_at:"2026-11-17T14:00"}))
      .toEqual({started_at:new Date("2026-11-17T14:00").toISOString()});
    expect(payloadForTaskEditor("edit_dates","completed_at",{completed_at:""}))
      .toEqual({completed_at:null});
    expect(payloadForTaskEditor("edit_dates","started_at",{started_at:""}))
      .toEqual({started_at:null});
  });

  it("retains server-required reason fields for deadline and status", () => {
    const required:Field[] = [
      {name:"deadline_at",label:"Дедлайн",type:"datetime",required:true},
      {name:"reason",label:"Причина",type:"textarea",required:true},
    ];
    expect(fieldsForTaskEditor("deadline","deadline_at",task,required)).toEqual(required);
    expect(payloadForTaskEditor("deadline","deadline_at",{deadline_at:"2026-11-20",reason:"Не успели"})).toBeNull();
  });
});
