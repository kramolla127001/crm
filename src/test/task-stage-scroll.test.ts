// @vitest-environment jsdom
import {afterEach,describe,expect,it,vi} from "vitest";
import {scrollToTaskModalElement} from "@/lib/task-stage-scroll";

afterEach(()=>{document.body.replaceChildren();vi.restoreAllMocks();});
describe("Task modal scrolling",()=>{
 it("moves the modal's scroll container to the current stage without scrolling the page",()=>{
  const parent=document.createElement("div");
  const main=document.createElement("main");
  main.setAttribute("data-task-scroll-container","");
  const stage=document.createElement("details");
  main.append(stage);parent.append(main);document.body.append(parent);
  main.scrollTop=40;
  vi.spyOn(main,"getBoundingClientRect").mockReturnValue({top:100} as DOMRect);
  vi.spyOn(stage,"getBoundingClientRect").mockReturnValue({top:410} as DOMRect);
  const scroll=vi.fn();
  main.scrollTo=scroll;
  const bodyScroll=vi.spyOn(window,"scrollTo").mockImplementation(()=>{});
  expect(scrollToTaskModalElement(stage)).toBe(true);
  expect(scroll).toHaveBeenCalledWith({top:334,behavior:"smooth"});
  expect(bodyScroll).not.toHaveBeenCalled();
 });
 it("does nothing if the target is outside the task modal",()=>{
  const stage=document.createElement("div");document.body.append(stage);
  expect(scrollToTaskModalElement(stage)).toBe(false);
 });
});
