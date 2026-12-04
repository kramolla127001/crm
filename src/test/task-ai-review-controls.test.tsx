// @vitest-environment jsdom
import { afterEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen } from "@testing-library/react";
import {
 TaskAiReviewDecisionButton, TaskAiReviewGalleryActions,
 TaskDesignReviewDecisionButton, TaskStylistApprovalButton, TaskStylistReviewBadge,
} from "@/components/tasks/detail/task-ai-review-controls";

afterEach(cleanup);
const managerProps = {
 canApprove:true, canReject:true, imageCount:3, selectedCount:0, onDecision:vi.fn(),
};
const stylistProps = {canVerifyStyle:true,verified:false,imageCount:3,onApprove:vi.fn()};

describe("Manager photo decisions",()=>{
 it("approves all when no photos are selected",()=>{
  const onDecision=vi.fn();
  render(<TaskAiReviewDecisionButton {...managerProps} onDecision={onDecision}/>);
  fireEvent.click(screen.getByRole("button",{name:"Утвердить"}));
  expect(onDecision).toHaveBeenCalledExactlyOnceWith("approve_ai");
 });
 it("rejects only selected photos and requires permission",()=>{
  const onDecision=vi.fn();
  const view=render(<TaskAiReviewDecisionButton {...managerProps}
   selectedCount={2} onDecision={onDecision}/>);
  fireEvent.click(screen.getByRole("button",{name:"Отправить на доработку (2)"}));
  expect(onDecision).toHaveBeenCalledExactlyOnceWith("reject_ai");
  view.rerender(<TaskAiReviewDecisionButton {...managerProps} selectedCount={2}
   canReject={false}/>);
  expect(screen.queryByRole("button",{name:/Отправить на доработку/})).not.toBeInTheDocument();
 });
 it("disables submission when uploading or with no images",()=>{
  const view=render(<TaskAiReviewDecisionButton {...managerProps} busy/>);
  expect(screen.getByRole("button",{name:"Утвердить"})).toBeDisabled();
  view.rerender(<TaskAiReviewDecisionButton {...managerProps} imageCount={0}/>);
  expect(screen.getByRole("button",{name:"Утвердить"})).toBeDisabled();
 });
});

describe("Stylist confirmation",()=>{
 it("shows pending status until stylist confirms the current cycle",()=>{
  const view=render(<TaskStylistReviewBadge verified={false}/>);
  const pending=screen.getByRole("status",{name:"Не проверено стилистом"});
  expect(pending).toBeInTheDocument();
  expect(pending).toHaveClass("border-tone-warn/35");
  expect(screen.queryByRole("status",{name:"Подтверждено стилистом"}))
   .not.toBeInTheDocument();
  view.rerender(<TaskStylistReviewBadge verified/>);
  const confirmed=screen.getByRole("status",{name:"Подтверждено стилистом"});
  expect(confirmed).toBeInTheDocument();
  expect(confirmed).toHaveClass("border-tone-success/35");
  expect(screen.queryByRole("status",{name:"Не проверено стилистом"}))
   .not.toBeInTheDocument();
 });
 it("uses the standard primary accent for stylist confirmation",()=>{
  const view=render(<TaskStylistApprovalButton {...stylistProps}/>);
  const confirm=screen.getByRole("button",{name:"Подтвердить (стилист)"});
  expect(confirm).toHaveClass("bg-primary","text-primary-foreground");
  view.rerender(<TaskStylistApprovalButton {...stylistProps} busy/>);
  expect(screen.getByRole("button",{name:"Подтвердить (стилист)"})).toBeDisabled();
 });
 it("confirms the entire set, without a rework action",()=>{
  const onApprove=vi.fn();
  render(<TaskStylistApprovalButton {...stylistProps} onApprove={onApprove}/>);
  fireEvent.click(screen.getByRole("button",{name:"Подтвердить (стилист)"}));
  expect(onApprove).toHaveBeenCalledExactlyOnceWith();
  expect(screen.queryByRole("button",{name:/доработку/})).not.toBeInTheDocument();
  expect(screen.queryByRole("textbox")).not.toBeInTheDocument();
 });
 it("hides the button for unassigned or already-confirmed tasks",()=>{
  const view=render(<TaskStylistApprovalButton {...stylistProps} canVerifyStyle={false}/>);
  expect(screen.queryByRole("button")).not.toBeInTheDocument();
  view.rerender(<TaskStylistApprovalButton {...stylistProps} verified/>);
  expect(screen.queryByRole("button")).not.toBeInTheDocument();
  view.rerender(<TaskStylistApprovalButton {...stylistProps} imageCount={0}/>);
  expect(screen.getByRole("button",{name:"Подтвердить (стилист)"})).toBeDisabled();
 });
});

describe("Combined gallery actions",()=>{
 const props=(overrides:Partial<React.ComponentProps<typeof TaskAiReviewGalleryActions>>={})=>({
  canVerifyStyle:true,verified:false,canApprove:true,canReject:true,
  selectedCount:0,imageCount:3,busy:false,onApproveStylist:vi.fn(),onDecision:vi.fn(),...overrides,
 });
 it("keeps stylist confirmation independent of manager approval",()=>{
  const input=props();
  const {container}=render(<TaskAiReviewGalleryActions {...input}/>);
  expect([...container.querySelectorAll("button")].map(x=>x.textContent))
   .toEqual(["Подтвердить (стилист)","Утвердить (руководитель)"]);
  fireEvent.click(screen.getByRole("button",{name:"Подтвердить (стилист)"}));
  expect(input.onApproveStylist).toHaveBeenCalledExactlyOnceWith();
  expect(input.onDecision).not.toHaveBeenCalled();
  fireEvent.click(screen.getByRole("button",{name:"Утвердить (руководитель)"}));
  expect(input.onDecision).toHaveBeenCalledExactlyOnceWith("approve_ai");
 });
 it("never gives a stylist-only role the photo-rejection action",()=>{
  const input=props({canApprove:false,canReject:false,selectedCount:2});
  render(<TaskAiReviewGalleryActions {...input}/>);
  expect(screen.getByRole("button",{name:"Подтвердить (стилист)"})).toBeInTheDocument();
  expect(screen.queryByRole("button",{name:/Отправить на доработку/})).not.toBeInTheDocument();
  fireEvent.click(screen.getByRole("button",{name:"Подтвердить (стилист)"}));
  expect(input.onApproveStylist).toHaveBeenCalledExactlyOnceWith();
 });
 it("retains independent superuser-manager rejection for selected photos",()=>{
  const input=props({splitReviewRoles:true,selectedCount:2});
  const {container}=render(<TaskAiReviewGalleryActions {...input}/>);
  expect([...container.querySelectorAll("button")].map(x=>x.textContent))
   .toEqual(["Подтвердить (стилист)","Отправить на доработку: 2 (руководитель)"]);
  fireEvent.click(screen.getByRole("button",{name:"Подтвердить (стилист)"}));
  expect(input.onApproveStylist).toHaveBeenCalledExactlyOnceWith();
  fireEvent.click(screen.getByRole("button",{name:"Отправить на доработку: 2 (руководитель)"}));
  expect(input.onDecision).toHaveBeenCalledExactlyOnceWith("reject_ai");
 });
 it("hides the stylist action when already verified or not assigned",()=>{
  const view=render(<TaskAiReviewGalleryActions {...props({verified:true,selectedCount:1})}/>);
  expect(screen.queryByRole("button",{name:/стилист/})).not.toBeInTheDocument();
  expect(screen.getByRole("button",{name:"Отправить на доработку (1)"})).toBeInTheDocument();
  view.rerender(<TaskAiReviewGalleryActions {...props({
   canVerifyStyle:false,splitReviewRoles:true,selectedCount:1,
  })}/>);
  expect(screen.queryByRole("button",{name:/стилист/})).not.toBeInTheDocument();
  expect(screen.getByRole("button",{name:"Отправить на доработку: 1 (руководитель)"})).toBeInTheDocument();
 });
 it("disables both decisions while busy",()=>{
  render(<TaskAiReviewGalleryActions {...props({busy:true})}/>);
  for(const button of screen.getAllByRole("button"))expect(button).toBeDisabled();
 });
});

describe("Design review remains unchanged",()=>{
 it("approves all designs without selection",()=>{
  const onDecision=vi.fn();
  render(<TaskDesignReviewDecisionButton {...managerProps} onDecision={onDecision}/>);
  fireEvent.click(screen.getByRole("button",{name:"Утвердить"}));
  expect(onDecision).toHaveBeenCalledWith("approve_design");
 });
 it("rejects chosen designs",()=>{
  const onDecision=vi.fn();
  render(<TaskDesignReviewDecisionButton {...managerProps} selectedCount={2} onDecision={onDecision}/>);
  fireEvent.click(screen.getByRole("button",{name:"Отправить на доработку (2)"}));
  expect(onDecision).toHaveBeenCalledWith("reject_design");
 });
});
