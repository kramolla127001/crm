// @vitest-environment jsdom
import {afterEach,describe,expect,it,vi} from "vitest";
import {cleanup,fireEvent,render,screen,within} from "@testing-library/react";
import {FileDropzone} from "@/components/tasks/upload";
import {
 TaskStylistReviewBadge,TaskStylistApprovalButton,
} from "@/components/tasks/detail/task-ai-review-controls";
import {stylistVerifiedCurrentCycle} from "@/lib/ai-review";

afterEach(cleanup);
function CreatorReviewGallery({
 currentCycle=1,checkedCycle=null,canConfirm=true,
}:{
 currentCycle?:number;checkedCycle?:number|null;canConfirm?:boolean;
}){
 const verified=stylistVerifiedCurrentCycle({
  current_cycle:currentCycle,stylist_reviewed_cycle:checkedCycle,
 });
 return <FileDropzone galleryTitle="Креатор" galleryCount={4}
  galleryBadge={<TaskStylistReviewBadge verified={verified}/>}
  galleryAction={<TaskStylistApprovalButton canVerifyStyle={canConfirm}
   verified={verified} imageCount={4} onApprove={vi.fn()}/>}
  disabled hideTrigger onFiles={()=>{}}>
  <div>Четыре фотографии креатора</div>
 </FileDropzone>;
}
describe("Stylist verification status beside creator gallery photo count",()=>{
 it("shows unverified beside the count before stylist confirmation",()=>{
  render(<CreatorReviewGallery/>);
  const gallery=screen.getByRole("group",{name:"Зона фотографий: Креатор"});
  const header=gallery.previousElementSibling as HTMLElement;
  expect(within(header).getByText("Креатор")).toBeInTheDocument();
  expect(within(header).getByLabelText("Фотографий: 4")).toBeInTheDocument();
  expect(within(header).getByRole("status",{name:"Не проверено стилистом"}))
   .toHaveClass("border-tone-warn/35");
  expect(within(header).getByRole("button",{name:"Подтвердить (стилист)"}))
   .toBeInTheDocument();
  expect(within(header).queryByRole("status",{name:"Подтверждено стилистом"}))
   .not.toBeInTheDocument();
 });
 it("turns green only when the current cycle is confirmed",()=>{
  render(<CreatorReviewGallery checkedCycle={1}/>);
  expect(screen.getByRole("status",{name:"Подтверждено стилистом"}))
   .toHaveClass("border-tone-success/35");
  expect(screen.queryByRole("button",{name:"Подтвердить (стилист)"}))
   .not.toBeInTheDocument();
 });
 it("resets to unverified for a later creator review cycle",()=>{
  render(<CreatorReviewGallery currentCycle={2} checkedCycle={1}/>);
  expect(screen.getByRole("status",{name:"Не проверено стилистом"})).toBeInTheDocument();
 });
 it("shows status to viewers who cannot themselves confirm",()=>{
  render(<CreatorReviewGallery canConfirm={false}/>);
  expect(screen.getByRole("status",{name:"Не проверено стилистом"})).toBeInTheDocument();
  expect(screen.queryByRole("button",{name:"Подтвердить (стилист)"}))
   .not.toBeInTheDocument();
 });
 it("keeps verification status visible in a collapsed creator gallery",()=>{
  render(<CreatorReviewGallery/>);
  fireEvent.click(screen.getByRole("button",{name:"Свернуть Креатор"}));
  expect(screen.getByRole("status",{name:"Не проверено стилистом"})).toBeInTheDocument();
  expect(screen.getByRole("button",{name:"Развернуть Креатор"}))
   .toHaveAttribute("aria-expanded","false");
 });
});
