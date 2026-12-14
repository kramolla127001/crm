// @vitest-environment jsdom
import {QueryClient,QueryClientProvider} from "@tanstack/react-query";
import {cleanup,fireEvent,render,screen,waitFor} from "@testing-library/react";
import {afterEach,beforeEach,describe,expect,it,vi} from "vitest";
import {PrimaryBoardDesigner} from "@/components/boards/primary-board-designer";
import {gateway,LocalApiError} from "@/lib/local-client";
import type {ProcessGraph} from "@/lib/api/processes";
vi.mock("@/lib/local-client",()=>({
 gateway:vi.fn(),
 LocalApiError:class extends Error{constructor(message:string,public status:number,public code?:string){super(message);}},
}));
const mock=vi.mocked(gateway);
const revision="9007199254740993";
const graph:ProcessGraph={stages:[
 {id:"s1",name:"Новая",is_initial:true,is_terminal:false,responsible_required:false},
 {id:"s2",name:"Завершена",is_initial:false,is_terminal:true,responsible_required:false},
],transitions:[{from_stage_id:"s1",to_stage_id:"s2",require_description:false,require_participant:false,require_confirmation:false,allowed_roles:[],completion_mode:"none",completion_count:null}],fields:[],form_layout:{},analytics_policy:{}};
const config={board:{id:"board",name:"Доска",active:true,columns:[{id:"a",name:"Новая",stage_ids:["s1"]},{id:"b",name:"Завершена",stage_ids:["s2"]}]},graph,configuration_revision:revision};
const saved=vi.fn();
function mount(boardId:string|null=null){const client=new QueryClient({defaultOptions:{queries:{retry:false}}});render(<QueryClientProvider client={client}><PrimaryBoardDesigner userId="owner" boardId={boardId} revision={revision} onClose={vi.fn()} onSaved={saved}/></QueryClientProvider>);}
const save=()=>screen.getByRole("button",{name:"Сохранить доску и перейти к представлениям"});
beforeEach(()=>{mock.mockReset();saved.mockClear();vi.spyOn(window,"confirm").mockReturnValue(true);});
afterEach(()=>{cleanup();vi.restoreAllMocks();});
describe("Unified board-first designer",()=>{
 it("creates the board and sequential graph with one atomic command and no manual mappings",async()=>{
  mock.mockResolvedValue({id:"board"} as never);mount();
  fireEvent.change(screen.getByLabelText("Название доски"),{target:{value:"  Продажи  "}});
  fireEvent.click(screen.getByRole("button",{name:"Добавить колонку"}));
  expect(save()).toBeDisabled();
  fireEvent.change(screen.getByLabelText("Название колонки 2"),{target:{value:"Работа"}});
  expect(screen.queryByText("Привязка опубликованных этапов")).not.toBeInTheDocument();
  fireEvent.click(save());await waitFor(()=>expect(saved).toHaveBeenCalledWith("board",false));
  expect(mock.mock.calls).toHaveLength(1);
  const [op,data]=mock.mock.calls[0]!;
  expect(op).toBe("crm_board_create");
  expect(data).toMatchObject({name:"Продажи",configuration_revision:revision,operation_id:expect.any(String)});
  const sent=(data as {graph:ProcessGraph}).graph;
  expect(sent.stages.map(s=>s.name)).toEqual(["Новая","Работа","Завершена"]);
  expect(sent.stages.map(s=>[s.is_initial,s.is_terminal])).toEqual([[true,false],[false,false],[false,true]]);
  expect(sent.transitions.map(e=>[e.from_stage_id,e.to_stage_id])).toEqual([[sent.stages[0]!.id,sent.stages[1]!.id],[sent.stages[1]!.id,sent.stages[2]!.id]]);
  expect(sent.transitions.every(e=>e.allowed_roles.length===0)).toBe(true);
 });
 it("edits by board identity, retaining physical graph identities and revision",async()=>{
  mock.mockImplementation(async op=>op==="crm_board_configuration_get"?config as never:{id:"board",access_review_required:false} as never);
  mount("board");await screen.findByDisplayValue("Доска");
  fireEvent.change(screen.getByLabelText("Название колонки 1"),{target:{value:"Получена"}});
  fireEvent.click(save());await waitFor(()=>expect(saved).toHaveBeenCalledWith("board",false));
  expect(mock).toHaveBeenCalledWith("crm_board_configuration_update",expect.objectContaining({board_id:"board",configuration_revision:revision,graph:expect.objectContaining({stages:[{...graph.stages[0],name:"Получена"},graph.stages[1]],transitions:graph.transitions})}));
 });
 it("does not render a write form for an invalid configuration response",async()=>{
  mock.mockResolvedValue({board:{id:"different"}} as never);mount("board");
  expect(await screen.findByRole("alert")).toHaveTextContent("Сервер не подтвердил");
  expect(screen.queryByRole("button",{name:"Сохранить доску и перейти к представлениям"})).not.toBeInTheDocument();
 });
 it("blocks blind overwrite after a revision conflict",async()=>{
  mock.mockRejectedValue(new LocalApiError("Конфликт",409,"CONFIGURATION_CONFLICT"));mount();
  fireEvent.change(screen.getByLabelText("Название доски"),{target:{value:"Продажи"}});
  fireEvent.click(save());await screen.findByText("Конфликт");
  expect(save()).toBeDisabled();expect(saved).not.toHaveBeenCalled();
  expect(mock.mock.calls).toHaveLength(1);
 });
 it("replays the exact command and operation ID after an uncertain response",async()=>{
  mock.mockRejectedValueOnce(new Error("Network uncertainty")).mockResolvedValueOnce({id:"board"} as never);mount();
  fireEvent.change(screen.getByLabelText("Название доски"),{target:{value:"Продажи"}});
  fireEvent.click(save());await screen.findByText("Network uncertainty");
  expect(screen.getByLabelText("Название доски")).toBeDisabled();
  fireEvent.click(screen.getByRole("button",{name:"Повторить сохранение"}));
  await waitFor(()=>expect(saved).toHaveBeenCalledWith("board",false));
  expect(mock.mock.calls).toHaveLength(2);expect(mock.mock.calls[1]).toEqual(mock.mock.calls[0]);
 });
});
