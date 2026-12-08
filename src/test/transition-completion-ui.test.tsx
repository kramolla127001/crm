// @vitest-environment jsdom
import {cleanup,fireEvent,render,screen} from "@testing-library/react";
import {afterEach,describe,expect,it,vi} from "vitest";
import {TransitionCompletion} from "@/components/requests/transition-completion";
import type {RequestDetail,CompletionStatus} from "@/lib/api/requests";
const status:CompletionStatus={mode:"all",required:2,confirmed:1,responsible_count:2,ready:false,my_approved:false,can_approve:true};
const fixture:RequestDetail={id:"q",number:"1",title:"Fixture",process_id:"p",process_name:"P",stage_id:"s",stage_name:"S",revision:"2",terminal:false,description:"",priority:"normal",version_id:"v",can_edit_description:false,transitions:[],completion_options:[{to_stage_id:"a",name:"Review",completion:status}]};
afterEach(cleanup);
describe("transition completion",()=>{
 it("allows explicit approval independent of transition permission",()=>{
  const save=vi.fn();render(<TransitionCompletion value={fixture} disabled={false} onApproval={save}/>);
  expect(screen.getByText("Подтверждено: 1 / 2. Ответственных: 2.")).toBeInTheDocument();
  fireEvent.click(screen.getByRole("button",{name:"Подтвердить выполнение"}));expect(save).toHaveBeenCalledExactlyOnceWith("a",true);
 });
 it("allows own withdrawal and blocks writes while stale",()=>{
  const save=vi.fn();render(<TransitionCompletion value={{...fixture,completion_options:[{to_stage_id:"a",name:"Review",completion:{...status,my_approved:true}}]}} disabled onApproval={save}/>);
  expect(screen.getByRole("button",{name:"Отозвать моё подтверждение"})).toBeDisabled();expect(save).not.toHaveBeenCalled();
 });
 it("shows unmet quorum to a transition actor without approval permission",()=>{
  render(<TransitionCompletion value={{...fixture,completion_options:[],transitions:[{to_stage_id:"a",name:"Review",require_confirmation:false,blocked_reason:"completion",completion:{...status,can_approve:false}}]}} disabled={false} onApproval={vi.fn()}/>);
  expect(screen.getByText("Ожидаются подтверждения.")).toBeInTheDocument();expect(screen.queryByRole("button")).not.toBeInTheDocument();
 });
});
