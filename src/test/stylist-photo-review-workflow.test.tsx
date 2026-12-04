// @vitest-environment jsdom
import {afterEach,describe,expect,it,vi} from "vitest";
import {cleanup,fireEvent,render,screen} from "@testing-library/react";
import {TaskPhotoCard} from "@/components/tasks/task-photo-card";
import {TaskAiReviewGalleryActions,TaskStylistReviewBadge} from "@/components/tasks/detail/task-ai-review-controls";
import {availableActions} from "@/lib/permissions";
import {availableReworkSelection} from "@/lib/rework-selection";
import type {AssetSlot,Profile,Task} from "@/lib/types";

vi.mock("@/lib/toast",()=>({toast:{error:vi.fn(),success:vi.fn(),warning:vi.fn()}}));
afterEach(cleanup);
const stylist:Profile={
 id:"stylist-a",role:"stylist",active:true,full_name:"Стилист",telegram:null,
 permissions:["styling.review","styling.claim_review"],
};
const task=(patch:Partial<Task>={}):Task=>({
 id:"task-1",number:77,status:"review",created_by:"manager",
 creator_id:"creator-a",stylist_id:stylist.id,current_cycle:3,
 stylist_reviewed_cycle:null,priority:"Medium",...patch,
} as Task);
const image=(id:string):AssetSlot=>({
 id,task_id:"task-1",kind:"ai",slot_number:id==="photo-a"?1:2,
 review_state:"pending",current_version_id:id+"-version",created_at:"2026-11-26T10:00:00Z",
 current:{
  id:id+"-version",slot_id:id,version_number:1,
  storage_path:"task-1/"+id+"/image.png",filename:id+".png",mime_type:"image/png",
  created_by:"creator-a",created_at:"2026-11-26T10:00:00Z",
 },versions:[],
});
const slots=[image("photo-a"),image("photo-b")];
function StylistReviewHarness({current=task(),onApprove=vi.fn()}:{
 current?:Task;onApprove?:()=>void;
}) {
 const actions=availableActions(current,stylist);
 return <>
  <TaskStylistReviewBadge verified={current.stylist_reviewed_cycle===current.current_cycle}/>
  <TaskAiReviewGalleryActions
   canVerifyStyle={actions.includes("stylist_review")}
   verified={current.stylist_reviewed_cycle===current.current_cycle}
   canApprove={false} canReject={false}
   selectedCount={0} imageCount={slots.length}
   onApproveStylist={onApprove} onDecision={()=>{}}
  />
  {slots.map(slot=><TaskPhotoCard key={slot.id} slot={slot} taskStatus="review"
   preview={<img src="data:image/png;base64," alt={slot.id}/>}
   selected={false} canReplace={false} canRemove={false} profiles={new Map()}
   onOpen={()=>{}} onDownload={()=>{}} onReplace={()=>{}} onRemove={()=>{}}
   onViewVersion={()=>{}}
  />)}
 </>;
}
describe("Stylist AI confirmation without photo selection",()=>{
 it("confirms the whole set directly without a conclusion form",()=>{
  const onApprove=vi.fn();
  render(<StylistReviewHarness onApprove={onApprove}/>);
  expect(screen.getByRole("status",{name:"Не проверено стилистом"})).toBeInTheDocument();
  expect(screen.queryByRole("status",{name:"Подтверждено стилистом"})).not.toBeInTheDocument();
  fireEvent.click(screen.getByRole("button",{name:"Подтвердить (стилист)"}));
  expect(onApprove).toHaveBeenCalledExactlyOnceWith();
  expect(screen.queryByRole("textbox")).not.toBeInTheDocument();
 });
 it("does not permit selecting or rejecting individual photos",()=>{
  render(<StylistReviewHarness/>);
  expect(availableReworkSelection("review",availableActions(task(),stylist))).toBeNull();
  expect(screen.queryByRole("button",{name:/Выбрать фото/})).not.toBeInTheDocument();
  expect(screen.queryByRole("button",{name:/Отправить на доработку/})).not.toBeInTheDocument();
  expect(screen.getByRole("button",{name:"Подтвердить (стилист)"})).toBeEnabled();
 });
 it("requires assignment only for the action, not for the informational status",()=>{
  const view=render(<StylistReviewHarness current={task({stylist_id:null})}/>);
  expect(screen.queryByRole("button",{name:"Подтвердить (стилист)"})).not.toBeInTheDocument();
  expect(screen.getByRole("status",{name:"Не проверено стилистом"})).toBeInTheDocument();
  expect(screen.queryByRole("status",{name:"Подтверждено стилистом"})).not.toBeInTheDocument();
  view.rerender(<StylistReviewHarness current={task({stylist_reviewed_cycle:3})}/>);
  expect(screen.queryByRole("button",{name:"Подтвердить (стилист)"})).not.toBeInTheDocument();
  expect(screen.getByRole("status",{name:"Подтверждено стилистом"})).toBeInTheDocument();
  expect(screen.queryByRole("status",{name:"Не проверено стилистом"})).not.toBeInTheDocument();
 });
});
