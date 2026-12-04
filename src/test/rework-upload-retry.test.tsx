// @vitest-environment jsdom
import {afterEach,describe,expect,it,vi} from "vitest";
import {cleanup,fireEvent,render,screen} from "@testing-library/react";
import {TaskPhotoCard} from "@/components/tasks/task-photo-card";
import {canReplaceAsset} from "@/lib/permissions";
import type {AssetSlot,AssetVersion,AssetKind,TaskStatus} from "@/lib/types";
import type {UploadItem} from "@/components/tasks/upload";

afterEach(cleanup);

const original:AssetVersion={
 id:"v1",slot_id:"slot-1",version_number:1,storage_path:"task/slot/old.png",
 filename:"rejected.png",mime_type:"image/png",created_by:"creator",
 created_at:"2026-11-25T10:00:00Z",
};
const mistaken:AssetVersion={
 ...original,id:"v2",version_number:2,filename:"wrong-fix.png",
 storage_path:"task/slot/wrong-fix.png",created_at:"2026-11-26T11:00:00Z",
};
const slot=(kind:AssetKind):AssetSlot=>({
 id:"slot-1",task_id:"task",kind,slot_number:1,review_state:"pending",
 current_version_id:mistaken.id,created_at:original.created_at,
 current:mistaken,versions:[original,mistaken],
});
const handlers=()=>({
 onOpen:vi.fn(),onDownload:vi.fn(),onReplace:vi.fn(),onRemove:vi.fn(),
 onViewVersion:vi.fn(),
});
function show(kind:"ai"|"design",actualStatus:TaskStatus,opts:{
 displayStatus?:TaskStatus;currentStage?:boolean;replacing?:UploadItem;allowed?:boolean;
}={}) {
 const callbacks=handlers();
 const props={
  slot:slot(kind),taskStatus:opts.displayStatus??actualStatus,
  versionSelectionStatus:actualStatus,isCurrentStage:opts.currentStage??true,
  canReplace:opts.allowed??canReplaceAsset(kind,true,"pending",actualStatus),
  canRemove:false,profiles:new Map(),preview:<img src="/sample.png" alt="Текущая версия"/>,
  ...callbacks,
 };
 const view=render(<TaskPhotoCard {...props} replacing={opts.replacing}/>);
 return {...view,...callbacks};
}

describe("Mistaken corrected photo on the rework stage",()=>{
 it.each([["ai","rework"],["design","design_rework"]] as const)(
  "allows re-uploading a corrected %s version while the task remains in %s",
  (kind,status)=>{
   const data=show(kind,status);
   expect(screen.getByRole("button",{name:"Заменить фотографию wrong-fix.png"})).toBeInTheDocument();
   expect(screen.getByRole("img",{name:"Текущая версия"})).toBeInTheDocument();
   const chooser=screen.getByLabelText("Выбрать замену для wrong-fix.png");
   const newFile=new File(["replacement"],"correct-again.png",{type:"image/png"});
   fireEvent.change(chooser,{target:{files:[newFile]}});
   expect(data.onReplace).toHaveBeenCalledExactlyOnceWith([newFile]);
   // The existing slot is reused; a third version is registered by uploadAsset.
   expect(data.onRemove).not.toHaveBeenCalled();
   data.unmount();
  }
 );
 it("uses the actual rework status even when the accordion heading shows Проверка",()=>{
  const data=show("ai","rework",{displayStatus:"review"});
  const input=screen.getByLabelText("Выбрать замену для wrong-fix.png");
  const replacement=new File(["fixed"],"better.png",{type:"image/png"});
  fireEvent.change(input,{target:{files:[replacement]}});
  expect(data.onReplace).toHaveBeenCalledExactlyOnceWith([replacement]);
 });
 it("does not allow editing the already submitted correction from the review stage",()=>{
  const data=show("ai","review");
  expect(screen.queryByText("Заменить исправление")).not.toBeInTheDocument();
  expect(screen.queryByLabelText("Выбрать замену для wrong-fix.png")).not.toBeInTheDocument();
  expect(data.onReplace).not.toHaveBeenCalled();
 });
 it("does not offer the replacement action for historical material",()=>{
  show("ai","rework",{currentStage:false,allowed:false});
  expect(screen.queryByText("Заменить исправление")).not.toBeInTheDocument();
  expect(screen.queryByLabelText("Выбрать замену для wrong-fix.png")).not.toBeInTheDocument();
 });
 it("blocks another replacement while a correction is still uploading",()=>{
  const pending:UploadItem={
   id:"upload-1",kind:"ai",file:new File(["x"],"correct-again.png",{type:"image/png"}),
   replacingSlotId:"slot-1",name:"correct-again.png",size:1,progress:35,stage:"upload",
   preview:"blob:sample",
  };
  const data=show("ai","rework",{replacing:pending});
  expect(screen.getByRole("button",{name:"Просмотреть фото wrong-fix.png"})).toBeDisabled();
  expect(screen.getByLabelText("Выбрать замену для wrong-fix.png")).toBeDisabled();
  expect(data.onReplace).not.toHaveBeenCalled();
 });
});
