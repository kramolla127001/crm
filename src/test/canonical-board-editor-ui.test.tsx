// @vitest-environment jsdom
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { BoardEditor } from "@/components/boards/canonical-board-editor";
import { gateway } from "@/lib/local-client";
import type { BoardConfig } from "@/lib/api/canonical-boards";
vi.mock("@/lib/local-client",()=>({gateway:vi.fn()}));

const revision = "9007199254740993";
const config: BoardConfig = {id:"board",name:"Test board",active:true,columns:[
  {id:"a",name:"Intake",stage_ids:["s1"]},{id:"b",name:"Done",stage_ids:[]}
],allowed_roles:[],configuration_revision:revision};
const catalog = {configuration_revision:revision,items:[{process_id:"p",version_id:"v",version_no:1,name:"Workflow",published:true,active:true},
  {process_id:"p",version_id:"draft",version_no:2,name:"Workflow",published:false,active:true}],next_offset:null,
  eligible_roles:[{slug:"custom",name:"Team role"}]};
const snapshot = {process_id:"p",version_id:"v",version_no:1,name:"Workflow",published:true,configuration_revision:revision,graph_valid:true,
  stages:[{id:"s1",name:"Initial stage",is_initial:true,is_terminal:false},{id:"s2",name:"Terminal stage",is_initial:false,is_terminal:true}],transitions:[]};
const saved = vi.fn();
const closed = vi.fn();
const mock = vi.mocked(gateway);
function setup(options:{viewer?:boolean;stale?:boolean;fail?:boolean}={}) {
  mock.mockImplementation(async op => {
    if(op==="crm_board_get")return (options.viewer?{id:"board",name:"Viewer",active:true,columns:[]}:config) as never;
    if(op==="crm_process_editor_list")return {...catalog,configuration_revision:options.stale?"9007199254740994":revision} as never;
    if(op==="crm_process_editor_get")return snapshot as never;
    if(op==="crm_board_save"){
      if(options.fail)throw new Error("Network uncertainty");
      return config as never;
    }
    throw new Error("Unexpected operation "+op);
  });
  const client = new QueryClient({defaultOptions:{queries:{retry:false}}});
  render(<QueryClientProvider client={client}><BoardEditor userId="owner" boardId="board" revision={revision} onClose={closed} onSaved={saved}/></QueryClientProvider>);
}
beforeEach(()=>{mock.mockReset();saved.mockClear();closed.mockClear();vi.spyOn(window,"confirm").mockReturnValue(true);});
afterEach(()=>{cleanup();vi.restoreAllMocks();});
describe("canonical board editor UI",()=>{
  it("uses only published versions, moves stages with confirmation and saves the exact revision",async()=>{
    setup();
    await waitFor(()=>expect(screen.getByLabelText("Название доски")).toBeEnabled());
    expect(screen.queryByRole("option",{name:"Workflow · v2"})).not.toBeInTheDocument();
    fireEvent.change(screen.getByLabelText("Колонка",{selector:"select"}),{target:{value:"b"}});
    fireEvent.change(screen.getByLabelText("Версия процесса"),{target:{value:"v"}});
    const stage = await screen.findByRole("checkbox",{name:"Initial stage"});
    fireEvent.click(stage);
    expect(window.confirm).toHaveBeenCalledWith(expect.stringContaining("Перенести этап"));
    fireEvent.click(screen.getByRole("checkbox",{name:"Team role"}));
    fireEvent.click(screen.getByRole("button",{name:"Сохранить доску"}));
    await waitFor(()=>expect(saved).toHaveBeenCalled());
    expect(mock).toHaveBeenCalledWith("crm_board_save",expect.objectContaining({
      configuration_revision:revision,allowed_roles:["custom"],columns:[
        {id:"a",name:"Intake",stage_ids:[]},{id:"b",name:"Done",stage_ids:["s1"]}
      ]
    }));
  });
  it("blocks save for outdated revision",async()=>{
    setup({stale:true});
    await screen.findByText("Конфигурация изменилась. Закройте редактор и откройте актуальную версию.");
    expect(screen.getByRole("button",{name:"Сохранить доску"})).toBeDisabled();
    expect(mock.mock.calls.some(([op])=>op==="crm_board_save")).toBe(false);
  });
  it("does not render a configuration editor for a viewer-only response",async()=>{
    setup({viewer:true});
    await screen.findByRole("alert");
    expect(screen.queryByRole("button",{name:"Сохранить доску"})).not.toBeInTheDocument();
    expect(mock.mock.calls.some(([op])=>op==="crm_process_editor_list")).toBe(false);
  });
  it("blocks retry after an uncertain save",async()=>{
    setup({fail:true});
    await waitFor(()=>expect(screen.getByLabelText("Название доски")).toBeEnabled());
    fireEvent.change(screen.getByLabelText("Название доски"),{target:{value:"Changed"}});
    fireEvent.click(screen.getByRole("button",{name:"Сохранить доску"}));
    await screen.findByText("Network uncertainty");
    const button=screen.getByRole("button",{name:"Сохранить доску"});
    expect(button).toBeDisabled();
    fireEvent.click(button);
    expect(mock.mock.calls.filter(([op])=>op==="crm_board_save")).toHaveLength(1);
    expect(saved).not.toHaveBeenCalled();
  });
});
