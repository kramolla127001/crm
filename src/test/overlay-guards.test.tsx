// @vitest-environment jsdom
import {afterEach,describe,expect,it,vi} from "vitest";
import {isToastTarget,keepOpenOnToastInteraction} from "@/lib/overlay-guards";

afterEach(()=>document.body.replaceChildren());
describe("Toasts above nested Radix modals",()=>{
 it("recognizes the close button as part of the toast layer",()=>{
  const container=document.createElement("ol");
  container.setAttribute("data-sonner-toaster","");
  const message=document.createElement("li");
  message.setAttribute("data-sonner-toast","");
  const close=document.createElement("button");
  close.setAttribute("aria-label","Закрыть уведомление");
  message.append(close);container.append(message);document.body.append(container);
  expect(isToastTarget(close)).toBe(true);
  const outside=vi.fn(),preventDefault=vi.fn();
  const guard=keepOpenOnToastInteraction(outside);
  guard({target:close,preventDefault});
  expect(preventDefault).toHaveBeenCalledOnce();
  expect(outside).not.toHaveBeenCalled();
 });
 it("preserves the original handler for genuine clicks outside",()=>{
  const target=document.createElement("button");
  document.body.append(target);
  const outside=vi.fn(),preventDefault=vi.fn();
  keepOpenOnToastInteraction(outside)({target,preventDefault});
  expect(outside).toHaveBeenCalledOnce();
  expect(preventDefault).not.toHaveBeenCalled();
 });
});
