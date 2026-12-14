// @vitest-environment jsdom
import {QueryClient,QueryClientProvider} from "@tanstack/react-query";
import {cleanup,fireEvent,render,screen,waitFor} from "@testing-library/react";
import {afterEach,beforeEach,describe,expect,it,vi} from "vitest";
import {BoardSavedViews} from "@/components/boards/board-saved-views";
import {BoardViewAssignments} from "@/components/boards/board-view-assignments";
import {gateway} from "@/lib/local-client";
vi.mock("@/lib/local-client",()=>({gateway:vi.fn()}));
const mock=vi.mocked(gateway);
const rev="9007199254740993";
const shared={id:"v",name:"Team template",search:"invoice",terminal:false,card_fields:["number"],revision:rev,group_by:"process"};
function mount(node:React.ReactNode){const client=new QueryClient({defaultOptions:{queries:{retry:false}}});render(<QueryClientProvider client={client}>{node}</QueryClientProvider>);}
beforeEach(()=>{mock.mockReset();vi.spyOn(window,"confirm").mockReturnValue(true);});
afterEach(()=>{cleanup();vi.restoreAllMocks();});
describe("team board UI",()=>{
 it("employee applies shared view without management controls",async()=>{
  mock.mockResolvedValue({items:[shared],can_manage:false} as never);
  const apply=vi.fn();mount(<BoardSavedViews shared userId="u" boardId="b" filters={{search:"",terminal:null}} personalFields={null} disabled={false} onApply={apply}/>);
  fireEvent.click(screen.getByText("Общие представления"));
  await screen.findByRole("option",{name:"Team template"});
  expect(screen.queryByLabelText("Название представления")).not.toBeInTheDocument();
  expect(screen.queryByRole("button",{name:"Архивировать представление"})).not.toBeInTheDocument();
  fireEvent.change(screen.getByLabelText("Сохранённое представление"),{target:{value:"v"}});
  fireEvent.click(screen.getByRole("button",{name:"Открыть представление"}));
  expect(apply).toHaveBeenCalledWith({search:"invoice",terminal:false},["number"],{column_order:[],hidden_columns:[]},"none","Team template");
  expect(mock).toHaveBeenCalledWith("crm_board_shared_views",{board_id:"b"});
 });
 it("owner can apply shared views in operational read-only mode without admin controls",async()=>{
  mock.mockResolvedValue({items:[shared],can_manage:true} as never);
  const apply=vi.fn();mount(<BoardSavedViews shared readOnly userId="owner" boardId="b" filters={{search:"",terminal:null}} personalFields={null} disabled={false} onApply={apply}/>);
  fireEvent.click(screen.getByText("Общие представления"));
  await screen.findByRole("option",{name:"Team template"});
  expect(screen.queryByLabelText("Название представления")).not.toBeInTheDocument();
  expect(screen.queryByRole("button",{name:"Архивировать представление"})).not.toBeInTheDocument();
  fireEvent.change(screen.getByLabelText("Сохранённое представление"),{target:{value:"v"}});
  fireEvent.click(screen.getByRole("button",{name:"Открыть представление"}));
  expect(apply).toHaveBeenCalledWith({search:"invoice",terminal:false},["number"],{column_order:[],hidden_columns:[]},"none","Team template");
 });
 it("owner saves a shared template atomically with shared scope",async()=>{
  let items=[shared];mock.mockImplementation(async(op,data)=>{
   if(op==="crm_board_shared_views")return {items,can_manage:true} as never;
   if(op==="crm_board_view_save_grouped"){const saved={...shared,...data,id:"new",revision:"0"};items=[...items,saved];return saved as never;}
   throw new Error("Unexpected "+op);
  });
  mount(<BoardSavedViews shared userId="owner" boardId="b" filters={{search:"ready",terminal:true}} personalFields={null} disabled={false} onApply={vi.fn()}/>);
  fireEvent.click(screen.getByText("Общие представления"));await screen.findByRole("option",{name:"Team template"});
  fireEvent.change(screen.getByLabelText("Название представления"),{target:{value:"Ready"}});
  fireEvent.change(screen.getByLabelText("Группировка представления"),{target:{value:"priority"}});
  fireEvent.click(screen.getByRole("button",{name:"Сохранить представление"}));await screen.findByText("Представление сохранено.");
  expect(mock).toHaveBeenCalledWith("crm_board_view_save_grouped",{board_id:"b",view_id:null,revision:null,name:"Ready",search:"ready",terminal:true,card_fields:null,shared:true,column_order:[],hidden_columns:[],group_by:"priority"});
 });
 it("assigns a shared view to a role without granting board access",async()=>{
  mock.mockImplementation(async op=>{
   if(op==="crm_board_view_assignments")return {configuration_revision:rev,items:[],employees:[],teams:[],roles:[{id:"operator",name:"Operator"}],views:[{id:"v",name:"Team template"}]} as never;
   if(op==="crm_board_view_assignment_set")return {configuration_revision:"9007199254740994",assignment:null} as never;
   throw new Error("Unexpected "+op);
  });
  mount(<BoardViewAssignments userId="owner" boardId="b" disabled={false}/>);
  await screen.findByRole("option",{name:"Team template"});
  fireEvent.change(screen.getByLabelText("Получатель"),{target:{value:"role"}});
  fireEvent.change(screen.getByLabelText("Кому"),{target:{value:"operator"}});
  fireEvent.change(screen.getByLabelText("Представление"),{target:{value:"v"}});
  fireEvent.click(screen.getByRole("button",{name:"Сохранить назначение"}));
  await screen.findByText("Назначение сохранено.");
  expect(mock).toHaveBeenCalledWith("crm_board_view_assignment_set",{board_id:"b",configuration_revision:rev,employee_id:null,team_id:null,role_slug:"operator",view_id:"v",priority:100});
  expect(mock.mock.calls.every(([op])=>["crm_board_view_assignments","crm_board_view_assignment_set"].includes(op))).toBe(true);
 });
});
