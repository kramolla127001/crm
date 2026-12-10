// @vitest-environment jsdom
import {QueryClient,QueryClientProvider} from "@tanstack/react-query";
import {cleanup,fireEvent,render,screen,waitFor} from "@testing-library/react";
import {afterEach,beforeEach,describe,expect,it,vi} from "vitest";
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
