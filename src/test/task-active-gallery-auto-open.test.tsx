// @vitest-environment jsdom
import {useEffect,useState} from "react";
import {afterEach,describe,expect,it} from "vitest";
import {cleanup,fireEvent,render,screen,waitFor,within} from "@testing-library/react";
import {TaskActivityFeed} from "@/components/tasks/detail/task-activity-feed";
import {FileDropzone} from "@/components/tasks/upload";
import {lastAvailableMaterialGallery} from "@/lib/material-gallery";
import type {ActivityStage} from "@/lib/task-activity";
import type {AssetKind,TaskStatus,Profile} from "@/lib/types";

afterEach(cleanup);
const profiles=new Map<string,Profile>();
const earlier:ActivityStage={
 id:"historic:creator",status:"in_progress",
 started_at:"2026-11-29T08:00:00Z",entries:[],
};
function Demo({
 status,kinds,visit="current-1",withHistory=true,
}:{
 status:TaskStatus;
 kinds:readonly AssetKind[];
 visit?:string;
 withHistory?:boolean;
}) {
 const [overrides,setOverrides]=useState<Record<string,boolean>>({});
 useEffect(()=>{setOverrides({})},[status,visit]);
 const current:ActivityStage={
  id:visit,status,started_at:"2026-11-30T08:00:00Z",entries:[],
 };
 const stages=withHistory?[current,earlier]:[current];
 return <TaskActivityFeed key={status+":"+visit} stages={stages} profiles={profiles}
  renderStageMedia={(stage,index)=>{
   const visible=index===0?kinds:["manager_reference","ai"] as AssetKind[];
   const open=lastAvailableMaterialGallery(visible,index===0);
   return <div>{visible.map(kind=>{
    const key=`${index===0?"active":"historic:"+stage.id}:${kind}`;
    return <FileDropzone key={key} galleryTitle={kind} galleryCount={1}
     onFiles={()=>{}} disabled hideTrigger
     galleryCollapsed={overrides[key]??(kind!==open)}
     onGalleryCollapsedChange={collapsed=>
      setOverrides(prev=>({...prev,[key]:collapsed}))}>
     <span>{kind} photo</span>
    </FileDropzone>;
   })}</div>;
  }}
 />;
}
function currentStage(container:HTMLElement){
 return within(container.querySelector<HTMLElement>("details#current-task-stage")!);
}
function currentToggles(container:HTMLElement){
 const stage=container.querySelector<HTMLDetailsElement>("details#current-task-stage")!;
 return [...stage.querySelectorAll('button[aria-expanded]')]
  .map(button=>({
   label:button.getAttribute("aria-label"),
   expanded:button.getAttribute("aria-expanded")==="true",
  }));
}
describe("Current task stage gallery auto-expansion",()=>{
 it("opens manager's reference gallery when it is the only one accessible for a stylist",()=>{
  const {container}=render(<Demo status="stylist" kinds={["manager_reference"]}/>);
  expect(currentToggles(container)).toEqual([
   {label:"Свернуть manager_reference",expanded:true},
  ]);
  const stages=[...container.querySelectorAll("details")];
  expect(stages.filter(stage=>stage.open)).toHaveLength(1);
  const previous=stages.find(stage=>stage.id!=="current-task-stage")!;
  fireEvent.click(previous.querySelector("summary")!);
  const historic=[...previous.querySelectorAll('button[aria-expanded]')];
  expect(historic.every(el=>el.getAttribute("aria-expanded")==="false")).toBe(true);
 });
 it("opens the last available current gallery and leaves earlier ones folded",()=>{
  const {container}=render(<Demo status="stylist"
   kinds={["manager_reference","stylist_reference"]}/>);
  expect(currentToggles(container)).toEqual([
   {label:"Развернуть manager_reference",expanded:false},
   {label:"Свернуть stylist_reference",expanded:true},
  ]);
 });
 it("honors manual toggles until the next workflow visit",async()=>{
  const {container,rerender}=render(<Demo status="in_progress"
   kinds={["manager_reference","stylist_reference","ai"]}/>);
  expect(currentToggles(container).map(x=>x.expanded)).toEqual([false,false,true]);
  fireEvent.click(currentStage(container).getByRole("button",{name:"Развернуть manager_reference"}));
  expect(currentToggles(container).map(x=>x.expanded)).toEqual([true,false,true]);
  fireEvent.click(currentStage(container).getByRole("button",{name:"Свернуть ai"}));
  expect(currentToggles(container).map(x=>x.expanded)).toEqual([true,false,false]);
  rerender(<Demo status="review" kinds={["manager_reference","stylist_reference","ai"]}
   visit="review-1"/>);
  await waitFor(()=>expect(currentToggles(container).map(x=>x.expanded))
   .toEqual([false,false,true]));
  expect([...container.querySelectorAll("details")].filter(el=>el.open)).toHaveLength(1);
 });
 it("reapplies automatic expansion when returning to the same status in a new visit",async()=>{
  const {container,rerender}=render(<Demo status="stylist"
   kinds={["manager_reference","stylist_reference"]} visit="stylist-visit-1"/>);
  fireEvent.click(currentStage(container).getByRole("button",{name:"Развернуть manager_reference"}));
  fireEvent.click(currentStage(container).getByRole("button",{name:"Свернуть stylist_reference"}));
  expect(currentToggles(container).map(x=>x.expanded)).toEqual([true,false]);
  // Reopening the same status can produce a new visit with the same workflow
  // substage; it must not inherit the previous visit's manual gallery choices.
  rerender(<Demo status="stylist"
   kinds={["manager_reference","stylist_reference"]} visit="stylist-visit-2"/>);
  await waitFor(()=>expect(currentToggles(container).map(x=>x.expanded))
   .toEqual([false,true]));
 });
 it("keeps manual opening of historical materials independent from the current gallery",()=>{
  const {container}=render(<Demo status="stylist"
   kinds={["manager_reference","stylist_reference"]}/>);
  const previous=[...container.querySelectorAll("details")]
   .find(el=>el.id!=="current-task-stage")!;
  fireEvent.click(previous.querySelector("summary")!);
  const historicButton=[...previous.querySelectorAll('button[aria-expanded]')]
   .find(el=>el.getAttribute("aria-label")==="Развернуть manager_reference")!;
  fireEvent.click(historicButton);
  expect(historicButton).toHaveAttribute("aria-expanded","true");
  expect(currentToggles(container).map(x=>x.expanded)).toEqual([false,true]);
 });
 it("starts folded when the current stage has no gallery",()=>{
  const {container}=render(<Demo status="ready" kinds={[]}/>);
  expect(currentToggles(container)).toEqual([]);
  expect(container.querySelector<HTMLDetailsElement>("details#current-task-stage")?.open).toBe(true);
 });
});
