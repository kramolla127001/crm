// @vitest-environment jsdom
import {QueryClient,QueryClientProvider} from "@tanstack/react-query";
import {cleanup,fireEvent,render,screen,waitFor,within} from "@testing-library/react";
import {afterEach,beforeEach,describe,expect,it,vi} from "vitest";
import {RequestBoardWorkspace} from "@/components/boards/request-board-workspace";
import {BoardSavedViews} from "@/components/boards/board-saved-views";
import {gateway} from "@/lib/local-client";
import type {SavedBoardView} from "@/lib/api/canonical-boards";
vi.mock("@/lib/local-client",()=>({gateway:vi.fn()}));
const mock=vi.mocked(gateway);
const original:SavedBoardView={id:"v",name:"My work",search:"invoice",terminal:false,card_fields:["number"],revision:"9007199254740993",group_by:"priority"};
const apply=vi.fn();
function setup(fail=false){
 let items=[original];
 mock.mockImplementation(async(op,data)=>{
  if(op==="crm_board_views")return {items} as never;
  if(op==="crm_board_view_save_grouped"){if(fail)throw new Error("Uncertain save");const saved={...original,...data,id:"new",revision:"0"} as SavedBoardView;items=[...items,saved];return saved as never;}
  if(op==="crm_board_view_archive"){items=[];return {id:"v",archived:true} as never;}
  throw new Error("Unexpected "+op);
 });
 const client=new QueryClient({defaultOptions:{queries:{retry:false}}});
 render(<QueryClientProvider client={client}><BoardSavedViews userId="me" boardId="b" filters={{search:"current",terminal:true}} personalFields={null} disabled={false} onApply={apply}/></QueryClientProvider>);
 fireEvent.click(screen.getByText("Мои представления"));
}
beforeEach(()=>{mock.mockReset();apply.mockClear();vi.spyOn(window,"confirm").mockReturnValue(true);});
afterEach(()=>{cleanup();vi.restoreAllMocks();});
describe("personal saved views UI",()=>{
 it("applies saved filter and personal fields, then resets to common view",async()=>{
  setup();await screen.findByRole("option",{name:"My work"});
  fireEvent.change(screen.getByLabelText("Сохранённое представление"),{target:{value:"v"}});
  fireEvent.click(screen.getByRole("button",{name:"Открыть представление"}));
  expect(apply).toHaveBeenLastCalledWith({search:"invoice",terminal:false},["number"],{column_order:[],hidden_columns:[]},"priority","My work");
  fireEvent.click(screen.getByRole("button",{name:"Общий вид доски"}));
  expect(apply).toHaveBeenLastCalledWith({search:"",terminal:null},null,{column_order:[],hidden_columns:[]},"none");
 });
 it("saves the applied filters, not an implicit board configuration",async()=>{
  setup();await screen.findByRole("option",{name:"My work"});
  fireEvent.change(screen.getByLabelText("Название представления"),{target:{value:"Done"}});
  fireEvent.change(screen.getByLabelText("Группировка представления"),{target:{value:"responsible"}});
  fireEvent.click(screen.getByRole("button",{name:"Сохранить представление"}));
  await screen.findByText("Представление сохранено.");
  expect(mock).toHaveBeenCalledWith("crm_board_view_save_grouped",{board_id:"b",view_id:null,revision:null,name:"Done",search:"current",terminal:true,card_fields:null,shared:false,column_order:[],hidden_columns:[],group_by:"responsible"});
 });
 it("archives by exact revision",async()=>{
  setup();await screen.findByRole("option",{name:"My work"});
  fireEvent.change(screen.getByLabelText("Сохранённое представление"),{target:{value:"v"}});
  fireEvent.click(screen.getByRole("button",{name:"Архивировать представление"}));
  await screen.findByText("Представление архивировано.");
  expect(mock).toHaveBeenCalledWith("crm_board_view_archive",{board_id:"b",view_id:"v",revision:original.revision});
 });
 it("locks uncertain mutation until successful refresh",async()=>{
  setup(true);await screen.findByRole("option",{name:"My work"});
  fireEvent.change(screen.getByLabelText("Название представления"),{target:{value:"Done"}});
  const save=screen.getByRole("button",{name:"Сохранить представление"});fireEvent.click(save);
  await screen.findByText("Uncertain save");expect(save).toBeDisabled();
  fireEvent.click(save);expect(mock.mock.calls.filter(([op])=>op==="crm_board_view_save_grouped")).toHaveLength(1);
  fireEvent.click(screen.getByRole("button",{name:"Обновить список представлений"}));
  await waitFor(()=>expect(screen.getByLabelText("Название представления")).toBeEnabled());
  expect(screen.getByLabelText("Название представления")).toHaveValue("");
 });
});


describe("operational request board selector",()=>{
 const a={id:"a",name:"Клиенты",active:true},b={id:"b",name:"Поддержка",active:true},inactive={id:"x",name:"Архив",active:false};
 const contexts=[{process_id:"p",version_id:"v"}];
 const key="crm.request-board:selector-test";
 function mount(boards:Array<typeof a>){
  window.localStorage.removeItem(key);
  mock.mockImplementation(async(op,data)=>{
   if(op==="crm_board_list")return {items:boards,next_offset:null} as never;
   if(op==="crm_board_get"){const board=boards.find(row=>row.id===data?.["board_id"]);if(!board)throw Error("Unknown board");return {...board,columns:[{id:"col",name:"Новые"}],creation_contexts:contexts} as never;}
   if(op==="crm_board_display")return {card_fields:["number"]} as never;
   if(op==="crm_board_effective_view")return {source:"standard",view:null} as never;
   if(op==="crm_board_wip_warnings"||op==="crm_board_views"||op==="crm_board_shared_views")return {items:[],can_manage:false} as never;
   if(op==="crm_board_cards_filtered")return {items:[],next_before:null} as never;
   throw Error("Unexpected "+op);
  });
  const client=new QueryClient({defaultOptions:{queries:{retry:false}}});
  const create=vi.fn(),open=vi.fn();
  const element=(view:"table"|"kanban")=><QueryClientProvider client={client}><RequestBoardWorkspace userId="selector-test" view={view} toolbar={null} allRequests={<p>Общий список</p>} onCreateRequest={create} onOpenRequest={open}/></QueryClientProvider>;
  const result=render(element("kanban"));
  return {create,client,rerenderMode:(view:"table"|"kanban")=>result.rerender(element(view))};
 }
 afterEach(()=>window.localStorage.removeItem(key));
 it("does not render a selector or creation button without an active board",async()=>{
  mount([inactive]);await screen.findByText("Нет доступных активных досок");
  expect(screen.queryByLabelText("Доступные доски")).not.toBeInTheDocument();
  expect(screen.queryByRole("button",{name:"Новая заявка"})).not.toBeInTheDocument();
 });
 it("automatically selects the only active board and creates in its context",async()=>{
  const {create}=mount([a,inactive]);
  const button=await screen.findByRole("button",{name:"Новая заявка"});
  await waitFor(()=>expect(button).toBeEnabled());
  expect(screen.queryByLabelText("Доступные доски")).not.toBeInTheDocument();
  fireEvent.click(button);
  expect(create).toHaveBeenCalledWith({id:"a",name:"Клиенты",contexts});
  await waitFor(()=>expect(window.localStorage.getItem(key)).toBe("a"));
 });
 it("lists only active boards and preserves selection and applied filters in both modes",async()=>{
  const {create,rerenderMode}=mount([a,b,inactive]);
  await screen.findByLabelText("Доступные доски");
  await waitFor(()=>expect(screen.getByLabelText("Доступные доски")).toBeEnabled());
  expect(screen.getByLabelText("Доступные доски")).toHaveValue("a");
  expect(screen.queryByRole("option",{name:"Архив"})).not.toBeInTheDocument();
  fireEvent.change(screen.getByLabelText("Доступные доски"),{target:{value:"b"}});
  await screen.findByText("Поддержка",{selector:"span"});
  const input=screen.getByLabelText("Поиск заявок на доске");
  fireEvent.change(input,{target:{value:"invoice"}});
  fireEvent.click(screen.getByRole("button",{name:"Применить"}));
  await waitFor(()=>expect(mock).toHaveBeenCalledWith("crm_board_cards_filtered",{board_id:"b",column_id:"col",before:null,limit:50,search:"invoice",terminal:null}));
  rerenderMode("table");
  expect(screen.getByLabelText("Доступные доски")).toHaveValue("b");
  expect(screen.getByLabelText("Поиск заявок на доске")).toHaveValue("invoice");
  expect(window.localStorage.getItem(key)).toBe("b");
  await waitFor(()=>expect(screen.getByRole("button",{name:"Новая заявка"})).toBeEnabled());
  fireEvent.click(screen.getByRole("button",{name:"Новая заявка"}));
  expect(create).toHaveBeenCalledWith({id:"b",name:"Поддержка",contexts});
  expect(screen.queryByRole("button",{name:"Конструктор досок"})).not.toBeInTheDocument();
 });
});

describe("silent board drag and drop",()=>{
 it("highlights only immediate targets, ignores forbidden drops and submits exactly one move without opening the editor",async()=>{
  let stage="from";
  const request={id:"q",number:"1",title:"Drag me",process_id:"p",process_name:"P",stage_id:"s0",stage_name:"From",revision:"9",terminal:false};
  const source={board_id:"drag-board",request_id:"q",source_column_id:"from",revision:"9"};
  mock.mockImplementation(async(op,data)=>{
   if(op==="crm_board_list")return {items:[{id:"drag-board",name:"Drag board",active:true}],next_offset:null} as never;
   if(op==="crm_board_get")return {id:"drag-board",name:"Drag board",active:true,columns:[{id:"from",name:"From"},{id:"to",name:"To"},{id:"forbidden",name:"Forbidden"}],creation_contexts:[]} as never;
   if(op==="crm_board_display")return {card_fields:["number"]} as never;
   if(op==="crm_board_effective_view")return {source:"standard",view:null} as never;
   if(["crm_board_wip_warnings","crm_board_views","crm_board_shared_views"].includes(op))return {items:[],can_manage:false} as never;
   if(op==="crm_board_cards_filtered")return {items:data?.["column_id"]===stage?[request]:[],next_before:null} as never;
   if(op==="crm_board_move_options")return {access_revision:"17",request_id:"q",source_column_id:"from",revision:"9",choices:[{direct_allowed:true,column_id:"to",column_name:"To",to_stage_id:"s1",name:"Next",require_confirmation:false,responsible_required:false,blocked_reason:null}]} as never;
   if(op==="crm_board_move"){stage="to";return {id:"q",revision:"10",stage_id:"s1"} as never;}
   throw Error("Unexpected "+op);
  });
  const client=new QueryClient({defaultOptions:{queries:{retry:false}}});
  render(<QueryClientProvider client={client}><RequestBoardWorkspace userId="drag-test" view="kanban" toolbar={null} allRequests={null} onOpenRequest={vi.fn()} onCreateRequest={vi.fn()}/></QueryClientProvider>);
  const card=(await screen.findByRole("button",{name:"Drag me"})).closest("article")!;
  const from=screen.getByRole("region",{name:"From"}),to=screen.getByRole("region",{name:"To"}),forbidden=screen.getByRole("region",{name:"Forbidden"});
  const dataTransfer={types:["application/x-crm-board-card"],setData:vi.fn(),effectAllowed:"move",dropEffect:"none"};
  await waitFor(()=>expect(card).toHaveAttribute("draggable","true"));
  fireEvent.dragStart(card,{dataTransfer});
  await waitFor(()=>expect(to).toHaveAttribute("data-drop-allowed","true"));
  expect(from).not.toHaveAttribute("data-drop-allowed");
  expect(forbidden).not.toHaveAttribute("data-drop-allowed");
  fireEvent.dragOver(forbidden,{dataTransfer});fireEvent.drop(forbidden,{dataTransfer});
  expect(mock.mock.calls.filter(([op])=>op==="crm_board_move")).toHaveLength(0);
  expect(screen.queryByRole("region",{name:"Перемещение карточки"})).not.toBeInTheDocument();
  fireEvent.dragOver(to,{dataTransfer});expect(to).toHaveClass("ring-primary/50");
  fireEvent.drop(to,{dataTransfer});fireEvent.dragEnd(card,{dataTransfer});
  await waitFor(()=>expect(mock).toHaveBeenCalledWith("crm_board_move",{...source,target_column_id:"to",to_stage_id:"s1",confirmed:false}));
  await waitFor(()=>expect(within(screen.getByRole("region",{name:"To"})).getByRole("button",{name:"Drag me"})).toBeInTheDocument());
  expect(mock.mock.calls.filter(([op])=>op==="crm_board_move")).toHaveLength(1);
  expect(screen.queryByText("Этап заявки изменён.")).not.toBeInTheDocument();
  expect(screen.queryByRole("region",{name:"Перемещение карточки"})).not.toBeInTheDocument();
 });
});
