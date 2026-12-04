// @vitest-environment jsdom
import {afterEach,describe,expect,it,vi} from "vitest";
import {cleanup,fireEvent,render,screen,within} from "@testing-library/react";
import {TaskActivityTabs} from "@/components/tasks/detail/task-activity-tabs";
import type {ActivityStage} from "@/lib/task-activity";
import type {AssetSlot,AssetVersion} from "@/lib/types";

// Photo layout must be testable without network-dependent signed Storage URLs.
vi.mock("@/components/tasks/signed-asset-image",()=>({
 SignedAssetImage:({path,alt,className}:{path:string;alt:string;className?:string})=>
  <img src={`/test/${path}`} alt={alt} className={className}/>,
}));
afterEach(cleanup);

const timestamp="2026-11-23T10:42:00Z";
const photos=Array.from({length:6},(_,i)=>({
 id:`version-${i}`,slot_id:`slot-${i}`,version_number:1,
 storage_path:`test/photo-${i}.jpg`,filename:`photo-${i}.jpg`,
 mime_type:"image/jpeg",created_at:timestamp,created_by:"manager",
} as AssetVersion));
const slots=photos.map((version,i)=>({
 id:version.slot_id,task_id:"task-67",kind:"manager_reference",
 slot_number:i+1,review_state:"pending",created_at:timestamp,
 current_version_id:version.id,current:version,versions:[version],
} as AssetSlot));
const stages:ActivityStage[]=[{
 id:"created",status:"to_do",started_at:"2026-11-23T08:59:00Z",
 entries:photos.map((version,i)=>({
  id:`upload-${i}`,source:"event" as const,action:"asset_version",
  actor_id:"manager",created_at:timestamp,status:"to_do" as const,
  details:{slot_id:version.slot_id,version:1,kind:"manager_reference"},
 })),
}];

describe("Photo positioning in the full-width task history",()=>{
 it("keeps historical attribution but never loads a purged photo",()=>{
  const expired:AssetVersion={...photos[0]!,file_purged_at:"2026-12-02T03:00:00Z"};
  const onlySlot:AssetSlot={...slots[0]!,current:expired,versions:[expired]};
  const history:ActivityStage={...stages[0]!,entries:stages[0]!.entries.slice(0,1)};
  render(<TaskActivityTabs stages={[history]} historyStages={[history]} logStages={[history]}
   canReadHistory canReadLogs slots={[onlySlot]} stageComments={[]}
   profiles={new Map()} canReadComments onOpenPhoto={vi.fn()}/>);
  fireEvent.keyDown(screen.getByRole("tab",{name:"История"}),{key:"Enter"});
  expect(screen.getByRole("note",{name:""})).toHaveTextContent("Файл удалён по сроку хранения");
  expect(screen.queryByRole("img",{name:expired.filename})).not.toBeInTheDocument();
  expect(screen.queryByRole("button",{name:`Просмотреть историческое фото ${expired.filename}`})).not.toBeInTheDocument();
  expect(screen.getByText("v1", {exact:false})).toBeInTheDocument();
 });
 it("wraps six uploaded photos into compact, fixed-max-width cards",()=>{
  render(<TaskActivityTabs stages={stages} historyStages={stages} logStages={stages}
   canReadHistory canReadLogs slots={slots} stageComments={[]}
   profiles={new Map()} canReadComments onOpenPhoto={vi.fn()}/>);
  fireEvent.keyDown(screen.getByRole("tab",{name:"История"}),{key:"Enter"});
  const galleries=screen.getAllByLabelText("Фотографии события");
  expect(galleries.length).toBeGreaterThan(0);
  for(const gallery of galleries){
   expect(gallery).toHaveClass("flex","flex-wrap","items-start");
   expect(gallery).not.toHaveClass("grid-cols-4");
  }
  const cards=screen.getAllByLabelText("Фотография из события загрузки");
  expect(cards).toHaveLength(6);
  for(const card of cards){
   expect(card).toHaveClass("max-w-40","shrink-0");
   expect(card.querySelector(".aspect-\\[16\\/10\\]")).not.toBeNull();
   const image=within(card).getByRole("img");
   expect(image).toHaveClass("object-contain");
  }
 });
});
