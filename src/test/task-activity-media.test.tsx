// @vitest-environment jsdom
import {afterEach,describe,expect,it,vi} from "vitest";
import {cleanup,fireEvent,render,screen,within} from "@testing-library/react";
import {TaskActivityFeed} from "@/components/tasks/detail/task-activity-feed";
import {EventHistoricalMedia} from "@/components/tasks/detail/task-history-media";
import {latestStageVisits} from "@/lib/task-activity";
import type {ActivityStage} from "@/lib/task-activity";
import type {AssetVersion,Profile} from "@/lib/types";

vi.mock("@/lib/api",()=>({signedUrl:vi.fn(async()=> "data:image/png;base64,")}));
afterEach(cleanup);

const versions:AssetVersion[]=[
 {id:"v1",slot_id:"a",version_number:1,filename:"first.png",
  storage_path:"task/a/first.png",created_at:"2026-11-18T11:00:00Z",
  created_by:"stylist-1",mime_type:"image/png"},
 {id:"v2",slot_id:"b",version_number:2,filename:"latest.png",
  storage_path:"task/b/latest.png",created_at:"2026-11-18T12:00:00Z",
  created_by:"stylist-1",mime_type:"image/png"},
];
const people=new Map<string,Profile>([
 ["stylist-1",{id:"stylist-1",full_name:"Стилист",role:"stylist",active:true,telegram:null}],
]);
const stage=(id:string,status:ActivityStage["status"],started_at:string):ActivityStage=>({
 id,status,started_at,entries:[{id:"event-"+id,action:"asset_version",actor_id:"stylist-1",
 created_at:started_at,details:null,status,source:"event"}],
});
const stages=[
 stage("latest-review","review","2026-11-18T14:00:00Z"),
 stage("old-review","review","2026-11-18T13:00:00Z"),
 stage("stylist","stylist","2026-11-18T10:00:00Z"),
];

describe("Stage overview separate from the audit history",()=>{
 it("shows only the latest visit to each status",()=>{
  const shown=latestStageVisits(stages);
  expect(shown.map(x=>x.id)).toEqual(["latest-review","stylist"]);
 });
 it("renders photos instead of events inside the stage",()=>{
  const onOpen=vi.fn();
  render(<TaskActivityFeed stages={latestStageVisits(stages)} profiles={people}
   renderStageMedia={item=>item.status==="stylist"?
    <div aria-label="Материалы этапа">
     {versions.map(version=><EventHistoricalMedia key={version.id}
      item={{kind:"stylist_reference",version}} onOpen={onOpen}/>)}
    </div>:<div>Нет фотографий</div>}
  />);
  expect(screen.queryByText("Загружена фотография")).not.toBeInTheDocument();
  const stylist=screen.getByText("У стилиста").closest("details")!;
  expect(stylist).not.toBeNull();
  fireEvent.click(within(stylist).getByText("У стилиста"));
  expect(within(stylist).getByText("latest.png")).toBeInTheDocument();
  const icon=within(stylist).getByRole("button",{name:"Просмотреть историческое фото latest.png"});
  expect(icon).toBeInTheDocument();
  fireEvent.click(icon);
  expect(onOpen).toHaveBeenCalledWith(versions[1]);
  expect(within(stylist).queryByText("Загружены фотографии")).not.toBeInTheDocument();
 });
});
