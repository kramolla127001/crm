// @vitest-environment jsdom
import { useState } from "react";
import { afterEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen } from "@testing-library/react";
import { TaskPhotoCard } from "@/components/tasks/task-photo-card";
import { TaskDesignReviewDecisionButton } from "@/components/tasks/detail/task-ai-review-controls";
import { canReplaceAsset } from "@/lib/permissions";
import { planKanbanTransition } from "@/lib/kanban-transition";
import type { AssetSlot, Profile, Task } from "@/lib/types";

afterEach(cleanup);

const profiles = new Map<string, Profile>();
const slot: AssetSlot = {
 id:"design-1",task_id:"task-1",kind:"design",slot_number:1,
 review_state:"pending",current_version_id:"design-v1",
 created_at:"2026-11-20T10:00:00Z",
 current:{
  id:"design-v1",slot_id:"design-1",version_number:1,
  storage_path:"task-1/design-1/image.png",filename:"design.png",
  mime_type:"image/png",created_at:"2026-11-20T10:00:00Z",created_by:null,
 },
 versions:[],
};

function DesignReviewHarness({onDecision=()=>{},canApprove=true,canReject=true,busy=false}:{
 onDecision?:(decision:"approve_design"|"reject_design")=>void;
 canApprove?:boolean;canReject?:boolean;busy?:boolean;
}) {
 const [selected,setSelected]=useState(false);
 return <>
  <div aria-label="Действия проверки дизайна">
   <TaskDesignReviewDecisionButton
    canApprove={canApprove} canReject={canReject} selectedCount={selected?1:0}
    imageCount={1} busy={busy} onDecision={onDecision}/>
  </div>
  <TaskPhotoCard slot={slot} taskStatus="design_review"
   preview={<img src="data:image/png;base64," alt="Макет"/>}
   selected={selected} onToggleSelect={()=>setSelected(current=>!current)}
   canReplace={false} canRemove={false} profiles={profiles}
   onOpen={()=>{}} onDownload={()=>{}} onReplace={()=>{}} onRemove={()=>{}}
   onViewVersion={()=>{}}/>
  <output data-testid="selected-design-count">{selected?1:0}</output>
 </>;
}

describe("Design review and selected-photo rework",()=>{
 it("restores manager approval in the design gallery header and rework after selecting a photo",()=>{
  const onDecision=vi.fn();
  render(<DesignReviewHarness onDecision={onDecision}/>);
  expect(screen.queryByText("Что нужно сделать")).not.toBeInTheDocument();
  fireEvent.click(screen.getByRole("button",{name:"Утвердить"}));
  expect(onDecision).toHaveBeenCalledWith("approve_design");

  fireEvent.click(screen.getByRole("button",{name:"Выбрать фото design.png"}));
  expect(screen.getByTestId("selected-design-count")).toHaveTextContent("1");
  expect(screen.queryByRole("button",{name:"Утвердить"})).not.toBeInTheDocument();
  fireEvent.click(screen.getByRole("button",{name:"Отправить на доработку (1)"}));
  expect(onDecision).toHaveBeenCalledWith("reject_design");

  fireEvent.click(screen.getByRole("button",{name:"Снять выбор фото design.png"}));
  expect(screen.getByTestId("selected-design-count")).toHaveTextContent("0");
  expect(screen.getByRole("button",{name:"Утвердить"})).toBeInTheDocument();
 });
 it("respects manager permissions and blocks decisions during mutations",()=>{
  const view=render(<DesignReviewHarness canApprove={false} canReject={false}/>);
  expect(screen.queryByRole("button",{name:"Утвердить"})).not.toBeInTheDocument();
  view.rerender(<DesignReviewHarness busy/>);
  expect(screen.getByRole("button",{name:"Утвердить"})).toBeDisabled();
 });
 it("still permits approval and selected-photo rework through the Details status selector",()=>{
  const reviewer={
   id:"head",role:"production_head",active:true,
   permissions:["design.approve","design.reject"],
  } as Profile;
  const task={id:"task-1",status:"design_review",created_by:"manager"} as Task;
  expect(planKanbanTransition(task,"completed",reviewer))
   .toEqual({action:"approve_design",immediate:true});
  expect(planKanbanTransition(task,"design_rework",reviewer))
   .toEqual({action:"reject_design",immediate:false});
 });

 it("replaces only rejected design photos during design rework",()=>{
  const rejected:AssetSlot={...slot,review_state:"rejected"};
  const onReplace=vi.fn();
  const {rerender}=render(
   <TaskPhotoCard slot={rejected} taskStatus="design_rework"
    preview={<img src="data:image/png;base64," alt="Макет"/>}
    canReplace={canReplaceAsset("design",true,"rejected","design_rework")}
    canRemove={false} profiles={profiles} onOpen={()=>{}} onDownload={()=>{}}
    onReplace={onReplace} onRemove={()=>{}} onViewVersion={()=>{}}/>
  );
  expect(screen.getByRole("button",{name:"Заменить фотографию design.png"})).toBeInTheDocument();
  expect(screen.queryByText("Нажмите на фото для замены")).not.toBeInTheDocument();
  const replacement=new File(["new design"],"design-v2.png",{type:"image/png"});
  fireEvent.change(screen.getByLabelText("Выбрать замену для design.png"),
   {target:{files:[replacement]}});
  expect(onReplace).toHaveBeenCalledWith([replacement]);

  rerender(<TaskPhotoCard slot={{...slot,review_state:"approved"}} taskStatus="design_rework"
   preview={<img src="data:image/png;base64," alt="Макет"/>}
   canReplace={canReplaceAsset("design",true,"approved","design_rework")}
   canRemove={false} profiles={profiles} onOpen={()=>{}} onDownload={()=>{}}
   onReplace={onReplace} onRemove={()=>{}} onViewVersion={()=>{}}/>);
  expect(screen.queryByRole("button",{name:"Заменить фотографию design.png"})).not.toBeInTheDocument();
 });
});
