// @vitest-environment jsdom
import {afterEach,describe,expect,it,vi} from "vitest";
import {cleanup,fireEvent,render,screen,waitFor} from "@testing-library/react";
import {TaskDetailsPanel} from "@/components/tasks/detail/task-details-panel";
const toastError=vi.hoisted(()=>vi.fn());
vi.mock("@/lib/toast",()=>({toast:{error:toastError,success:vi.fn(),warning:vi.fn()}}));
import type {Task} from "@/lib/types";
afterEach(()=>{cleanup();toastError.mockClear();});
const task={
 id:"1",number:14,status:"review",priority:"Medium",ld_article:"LD-101",category:{name:"Воронка для ГФ"},
 initiator:{id:"m",full_name:"Анна Петрова",telegram:null,role:"sales_manager",active:true},
 creator:null,stylist:null,designer:null,created_at:"2026-11-17T10:00:00Z",
 deadline_at:null,started_at:"2026-11-17T11:00:00Z",completed_at:null,
} as unknown as Task;
describe("Task details sidebar",()=>{
 it("shows assigned staff as text only, without circular initial icons",()=>{
  const member={id:"staff",full_name:"Никита Алексеев",telegram:null,role:"creator",active:true} as const;
  const assigned={...task,manager:member,creator:member,stylist:member,designer:member} as Task;
  const {container}=render(<TaskDetailsPanel task={assigned} getEditor={()=>undefined}/>);
  for(const label of ["Менеджеры","Креатор","Стилист","Дизайнер"]){
   const row=[...container.querySelectorAll("dl > div")]
    .find(el=>el.querySelector("dt")?.textContent===label);
   expect(row).toBeDefined();
   expect(row?.querySelector("dd")).toHaveTextContent("Никита Алексеев");
   expect(row?.querySelector("dd .rounded-full")).toBeNull();
  }
 });
 it("renders both assigned manager nicknames one below the other",()=>{
  const manager={id:"m1",full_name:"Первый менеджер",telegram:null,role:"sales_manager",active:true};
  const second={id:"m2",full_name:"Второй менеджер",telegram:null,role:"sales_manager",active:true};
  const assigned={...task,manager,secondary_manager:second,manager_id:"m1",secondary_manager_id:"m2"} as Task;
  const {container}=render(<TaskDetailsPanel task={assigned} getEditor={()=>undefined}/>);
  const row=[...container.querySelectorAll("dl > div")].find(el=>el.querySelector("dt")?.textContent==="Менеджеры");
  expect(row?.querySelector("dd")).toHaveTextContent("Первый менеджер");
  expect(row?.querySelector("dd")).toHaveTextContent("Второй менеджер");
  expect(row?.querySelector("[aria-label='Назначенные менеджеры']")).toBeInTheDocument();
  expect(row?.querySelectorAll("[aria-label='Назначенные менеджеры']")).toHaveLength(1);
  expect(row?.querySelectorAll("[aria-label='Назначенные менеджеры'] span[title]")).toHaveLength(2);
  expect(row?.querySelector("svg")).toBeNull();
 });
 it("keeps empty staff fields readable without an icon",()=>{
  const {container}=render(<TaskDetailsPanel task={task} getEditor={()=>undefined}/>);
  for(const label of ["Креатор","Стилист","Дизайнер"]){
   const row=[...container.querySelectorAll("dl > div")]
    .find(el=>el.querySelector("dt")?.textContent===label);
   expect(row?.querySelector("dd")).toHaveTextContent("—");
   expect(row?.querySelector("dd .rounded-full")).toBeNull();
  }
 });
 it("shows the requested property order",()=>{
  render(<TaskDetailsPanel task={task} getEditor={()=>undefined}/>);
  expect(screen.queryByRole("heading",{name:"Сведения"})).not.toBeInTheDocument();
  expect(screen.getByText("Статус")).toBeInTheDocument();
  const labels=screen.getAllByText(/^(Статус|Категория|Артикул|Товар|Приоритет|Менеджеры|Креатор|Стилист|Дизайнер|Дата создания|Дата начала работы|Срок исполнения|Дата завершения|Описание)$/).map(x=>x.textContent);
  expect(labels).toEqual(["Статус","Категория","Артикул","Товар","Приоритет","Менеджеры","Креатор","Стилист","Дизайнер","Дата создания","Дата начала работы","Срок исполнения","Дата завершения","Описание"]);
  expect(screen.queryByText("Инициатор")).not.toBeInTheDocument();
 });
 it("places the product immediately beneath the article and description after all other details",()=>{
  const taskWithContent={...task,product_url:"https://example.com/item",
   description:"Техническое описание заказа"} as Task;
  const {container}=render(<TaskDetailsPanel task={taskWithContent}
   getEditor={()=>undefined}/>);
  expect(screen.getByRole("link",{name:"Открыть товар"}))
   .toHaveAttribute("href","https://example.com/item");
  expect(screen.getByText("Техническое описание заказа")).toBeInTheDocument();
  const termLabels=[...container.querySelectorAll("dt")].map(el=>el.textContent);
  expect(termLabels.indexOf("Товар")).toBe(termLabels.indexOf("Артикул")+1);
  expect(screen.getByRole("heading",{name:"Описание"}).compareDocumentPosition(
   screen.getByText("Дата завершения")) & Node.DOCUMENT_POSITION_PRECEDING).toBeTruthy();
  expect(screen.getAllByText("Товар")).toHaveLength(1);
 });

 it("preserves inline editing for the moved product and description",async()=>{
  const onProductUrlSave=vi.fn(async(_next:string)=>undefined);
  const onDescriptionSave=vi.fn(async(_next:string)=>undefined);
  render(<TaskDetailsPanel task={{...task,product_url:"https://example.com/old",
   description:"Старое описание"} as Task}
   getEditor={action=>action==="update"?vi.fn():undefined}
   onProductUrlSave={onProductUrlSave} onDescriptionSave={onDescriptionSave}/>);
  fireEvent.click(screen.getByRole("button",{name:"Редактировать поле «Ссылка на товар»"}));
  fireEvent.change(screen.getByRole("textbox",{name:"Ссылка на товар"}),{
   target:{value:"https://example.com/new"}});
  fireEvent.click(screen.getByRole("button",{name:"Сохранить"}));
  await waitFor(()=>expect(onProductUrlSave).toHaveBeenCalledWith("https://example.com/new"));
  fireEvent.click(screen.getByRole("button",{name:"Редактировать поле «Описание»"}));
  fireEvent.change(screen.getByRole("textbox",{name:"Описание заявки"}),{
   target:{value:"Новое описание"}});
  fireEvent.click(screen.getByRole("button",{name:"Сохранить"}));
  await waitFor(()=>expect(onDescriptionSave).toHaveBeenCalledWith("Новое описание"));
 });

 it("does not expose editing the moved fields without permission",()=>{
  render(<TaskDetailsPanel task={task} getEditor={()=>undefined}
   onProductUrlSave={vi.fn(async()=>undefined)}
   onDescriptionSave={vi.fn(async()=>undefined)}/>);
  expect(screen.queryByRole("button",{name:"Редактировать поле «Ссылка на товар»"}))
   .not.toBeInTheDocument();
  expect(screen.queryByRole("button",{name:"Редактировать поле «Описание»"}))
   .not.toBeInTheDocument();
 });

 it("edits the article inside Details without opening the old side panel",async()=>{
  const openEditor=vi.fn();
  const onSave=vi.fn(async (_next:string)=>undefined);
  render(<TaskDetailsPanel task={task}
   getEditor={action=>action==="update"?openEditor:undefined}
   onArticleSave={onSave}/>);
  fireEvent.click(screen.getByRole("button",{name:"Редактировать поле «Артикул»"}));
  expect(screen.getByRole("textbox",{name:"Артикул товара"})).toHaveValue("LD-101");
  expect(openEditor).not.toHaveBeenCalled();
  expect(screen.queryByRole("button",{name:"Редактировать поле «Категория»"})).not.toBeInTheDocument();
  fireEvent.change(screen.getByRole("textbox",{name:"Артикул товара"}),{target:{value:"LD-202"}});
  fireEvent.click(screen.getByRole("button",{name:"Сохранить"}));
  await waitFor(()=>expect(onSave).toHaveBeenCalledWith("LD-202"));
  expect(screen.queryByRole("textbox",{name:"Артикул товара"})).not.toBeInTheDocument();
 });
 it("keeps article read-only when editing is not permitted",()=>{
  render(<TaskDetailsPanel task={task} getEditor={()=>undefined}
   onArticleSave={vi.fn(async (_next:string)=>undefined)}/>);
  expect(screen.getByText("LD-101")).toBeInTheDocument();
  expect(screen.queryByRole("button",{name:"Редактировать поле «Артикул»"})).not.toBeInTheDocument();
 });
});

describe("Direct date editing from task details",()=>{
 const canEditDates=(action:string)=>action==="edit_dates"||action==="deadline"?vi.fn():undefined;

 it("opens a calendar on the date field itself, not a pencil or edit panel",async()=>{
  const save=vi.fn(async (_field:string, _value:string|null, _reason:string)=>undefined);
  render(<TaskDetailsPanel task={task} getEditor={canEditDates} onDateSave={save}/>);
  expect(screen.queryByRole("button",{name:"Редактировать поле «Дата начала работы»"})).not.toBeInTheDocument();
  expect(screen.queryByRole("button",{name:"Редактировать поле «Срок исполнения»"})).not.toBeInTheDocument();
  expect(screen.getByText("Дата создания")).toBeInTheDocument();
  fireEvent.click(screen.getByRole("button",{name:"Открыть календарь: Дата начала работы"}));
  const time=screen.getByLabelText("Время");
  expect(time).toHaveAttribute("type","time");
  fireEvent.change(time,{target:{value:"15:20"}});
  fireEvent.click(screen.getByRole("button",{name:"Сохранить"}));
  await waitFor(()=>expect(save).toHaveBeenCalledOnce());
  const [field,value]=save.mock.calls[0]??[];
  expect(field).toBe("started_at");
  expect(value).toBe(new Date(2026,10,17,15,20).toISOString());
 });

 it("shows only the calendar icon in the editable deadline field",()=>{
  const withDeadline={...task,deadline_at:"2026-11-20T11:22:00Z"} as Task;
  render(<TaskDetailsPanel task={withDeadline} getEditor={a=>a==="deadline"?vi.fn():undefined}
   onDateSave={vi.fn(async (_field:string,_date:string|null,_reason:string)=>undefined)}/>);
  const trigger=screen.getByRole("button",{name:"Открыть календарь: Срок исполнения"});
  expect(trigger).toBeInTheDocument();
  // The date label no longer adds a clock or overdue icon next to the calendar icon.
  expect(trigger.querySelectorAll("svg")).toHaveLength(1);
 });

 it("requires a reason before saving a modified deadline",async()=>{
  const save=vi.fn(async (_field:string, _value:string|null, _reason:string)=>undefined);
  const withDeadline={...task,deadline_at:"2026-11-20T11:22:00Z"} as Task;
  render(<TaskDetailsPanel task={withDeadline} getEditor={canEditDates} onDateSave={save}/>);
  fireEvent.click(screen.getByRole("button",{name:"Открыть календарь: Срок исполнения"}));
  fireEvent.change(screen.getByLabelText("Время"),{target:{value:"19:30"}});
  fireEvent.click(screen.getByRole("button",{name:"Сохранить"}));
  expect(toastError).toHaveBeenCalledWith("Заявка №14: Укажите причину изменения срока");
  expect(screen.queryByRole("alert")).not.toBeInTheDocument();
  expect(save).not.toHaveBeenCalled();
  fireEvent.change(screen.getByLabelText("Причина изменения срока"),{target:{value:"Перенос срока по согласованию"}});
  fireEvent.click(screen.getByRole("button",{name:"Сохранить"}));
  await waitFor(()=>expect(save).toHaveBeenCalledOnce());
  expect(save.mock.calls[0]?.[0]).toBe("deadline_at");
  expect(save.mock.calls[0]?.[2]).toBe("Перенос срока по согласованию");
 });

 it("allows clearing a manually entered completion date",async()=>{
  const save=vi.fn(async (_field:string, _value:string|null, _reason:string)=>undefined);
  const completed={...task,completed_at:"2026-11-17T12:00:00Z"} as Task;
  render(<TaskDetailsPanel task={completed} getEditor={canEditDates} onDateSave={save}/>);
  fireEvent.click(screen.getByRole("button",{name:"Открыть календарь: Дата завершения"}));
  fireEvent.click(screen.getByRole("button",{name:"Очистить"}));
  await waitFor(()=>expect(save).toHaveBeenCalledWith("completed_at",null,""));
 });

 it("keeps dates read-only without the role permission",()=>{
  render(<TaskDetailsPanel task={task} getEditor={()=>undefined} onDateSave={vi.fn(async()=>undefined)}/>);
  expect(screen.queryByRole("button",{name:/Открыть календарь/})).not.toBeInTheDocument();
  expect(screen.queryByRole("button",{name:"Редактировать поле «Дата начала работы»"})).not.toBeInTheDocument();
 });
});

describe("Review and rework status in task details",()=>{
 it.each([
  ["review","У креатора","На проверке"],
  ["rework","У креатора","На доработке"],
  ["design_review","У дизайнера","На проверке"],
  ["design_rework","У дизайнера","На доработке"],
 ] as const)("renders the correct main review and exact substate for %s",(status,label,substate)=>{
  render(<TaskDetailsPanel task={{...task,status} as Task} getEditor={()=>undefined}/>);
  expect(screen.getByText(label)).toBeInTheDocument();
  expect(screen.getByText(substate)).toBeInTheDocument();
  expect(screen.queryByText("Доработка дизайна")).not.toBeInTheDocument();
 });
});

describe("Status tag headings on the task details screen",()=>{
 it.each([
  ["to_do","К выполнению","К выполнению","testing"],
  ["stylist","У стилиста","К выполнению","testing"],
  ["in_progress","У креатора","В работе","testing"],
  ["ready","У дизайнера","К выполнению","design"],
  ["ready","У тестировщика","К тестированию","testing"],
  ["design","У дизайнера","В работе","design"],
  ["testing","У тестировщика","В работе","testing"],
  ["completed","Завершено","Завершено","testing"],
  ["cancelled","Отменено","Отменено","testing"],
 ] as const)("shows %s as %s on %s route",(status,heading,stage,route)=>{
  const current={...task,status,category:{...task.category,route}} as Task;
  const {container}=render(<TaskDetailsPanel task={current} getEditor={()=>undefined}/>);
  const statusRow=[...container.querySelectorAll("dl > div")].find(
   row=>row.querySelector("dt")?.textContent==="Статус");
  expect(statusRow?.querySelector("dd")).toHaveTextContent(heading);
  expect(statusRow?.querySelector("dd > div > span")).toHaveAttribute(
   "title",heading===stage?heading:`${heading}: ${stage}`);
 });
});
 
describe("Status-only navigation inside task details",()=>{
 it("does not expose the old workflow actions dropdown",()=>{
  render(<TaskDetailsPanel task={task} getEditor={()=>undefined}/>);
  expect(screen.getByText("Статус")).toBeInTheDocument();
  expect(screen.queryByRole("button",{name:"Действия по заявке"})).not.toBeInTheDocument();
  expect(screen.queryByText("Отправить на проверку")).not.toBeInTheDocument();
  expect(screen.queryByText("Отменить заявку")).not.toBeInTheDocument();
 });
});
