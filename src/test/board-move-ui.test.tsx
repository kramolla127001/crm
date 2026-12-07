// @vitest-environment jsdom
import {QueryClient,QueryClientProvider} from "@tanstack/react-query";
import {cleanup,fireEvent,render,screen,waitFor} from "@testing-library/react";
import {afterEach,beforeEach,describe,expect,it,vi} from "vitest";
import {BoardCardMove} from "@/components/boards/board-card-move";
import {gateway} from "@/lib/local-client";
import type {BoardMoveOptions} from "@/lib/api/canonical-boards";
vi.mock("@/lib/local-client",()=>({gateway:vi.fn()}));
const source={board_id:"board",request_id:"request",source_column_id:"source",revision:"9007199254740993"};
const options:BoardMoveOptions={request_id:"request",source_column_id:"source",revision:source.revision,choices:[
 {to_stage_id:"a",name:"Approve",column_id:"target",column_name:"Review",require_confirmation:true,blocked_reason:null},
 {to_stage_id:"b",name:"Finish",column_id:"target",column_name:"Review",require_confirmation:false,blocked_reason:"description"},
 {to_stage_id:"c",name:"Other",column_id:"other",column_name:"Other",require_confirmation:false,blocked_reason:null}
]};
const mock=vi.mocked(gateway);
const refresh=vi.fn();
const close=vi.fn();
function setup({target="target",stale=false,fail=false}:{target?:string|null;stale?:boolean;fail?:boolean}={}){
 mock.mockImplementation(async op=>{
  if(op==="crm_board_move_options")return {...options,revision:stale?"9007199254740994":source.revision} as never;
  if(op==="crm_board_move"){if(fail)throw new Error("Uncertain mutation");return {id:"request",revision:"9007199254740994",stage_id:"a"} as never;}
  throw new Error("Unexpected operation "+op);
 });
 const client=new QueryClient({defaultOptions:{queries:{retry:false}}});
 render(<QueryClientProvider client={client}><BoardCardMove userId="employee" source={source} title="Fixture" target={target} onClose={close} onRefresh={refresh}/></QueryClientProvider>);
}
beforeEach(()=>{mock.mockReset();refresh.mockClear();close.mockClear();});
afterEach(cleanup);
describe("board card move UI",()=>{
 it("selects explicit stage, shows blocked conditions and requires confirmation",async()=>{
  setup();
  const valid=await screen.findByRole("radio",{name:"Review / Approve"});
  expect(screen.getByRole("radio",{name:/Review \/ Finish/})).toBeDisabled();
  expect(screen.queryByRole("radio",{name:"Other / Other"})).not.toBeInTheDocument();
  const button=screen.getByRole("button",{name:"Переместить"});
  expect(button).toBeDisabled();
  fireEvent.click(valid);
  expect(button).toBeDisabled();
  fireEvent.click(screen.getByRole("checkbox",{name:/Подтверждаю переход/}));
  expect(button).toBeEnabled();
  fireEvent.click(button);
  await waitFor(()=>expect(refresh).toHaveBeenCalledWith("Этап заявки изменён."));
  expect(mock).toHaveBeenCalledWith("crm_board_move",{...source,target_column_id:"target",to_stage_id:"a",confirmed:true});
 });
 it("shows all permitted columns via the keyboard action",async()=>{
  setup({target:null});
  await screen.findByRole("radio",{name:"Other / Other"});
  expect(screen.getAllByRole("radio")).toHaveLength(3);
 });
 it("blocks stale option response",async()=>{
  setup({stale:true});
  await screen.findByText("Данные заявки изменились. Обновите доску.");
  expect(screen.getByRole("button",{name:"Переместить"})).toBeDisabled();
  expect(mock.mock.calls.some(([op])=>op==="crm_board_move")).toBe(false);
 });
 it("blocks repeat mutation after uncertain failure until refresh",async()=>{
  setup({fail:true});
  fireEvent.click(await screen.findByRole("radio",{name:"Review / Approve"}));
  fireEvent.click(screen.getByRole("checkbox",{name:/Подтверждаю переход/}));
  fireEvent.click(screen.getByRole("button",{name:"Переместить"}));
  await screen.findByText("Uncertain mutation");
  expect(screen.getByRole("button",{name:"Переместить"})).toBeDisabled();
  expect(screen.getByRole("button",{name:"Отмена"})).toBeDisabled();
  expect(mock.mock.calls.filter(([op])=>op==="crm_board_move")).toHaveLength(1);
  fireEvent.click(screen.getByRole("button",{name:"Обновить доску"}));
  expect(refresh).toHaveBeenCalledWith("");
 });
});
