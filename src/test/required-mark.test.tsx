// @vitest-environment jsdom
import {afterEach,describe,expect,it} from "vitest";
import {cleanup,render,screen,waitFor} from "@testing-library/react";
import {Dialog,DialogContent,DialogHeader,DialogTitle} from "@/components/ui/dialog";
import {RequiredMark} from "@/components/ui/required-mark";
import {Label} from "@/components/ui/label";
import {Input} from "@/components/ui/input";

afterEach(cleanup);

describe("Required-field asterisk in modal dialogs",()=>{
 it("does not receive automatic dialog focus or show its tooltip when opening",async()=>{
  render(<Dialog open>
   <DialogContent>
    <DialogHeader><DialogTitle>Новая заявка</DialogTitle></DialogHeader>
    <Label htmlFor="category">Категория<RequiredMark/></Label>
    <Input id="category" required/>
    <Label htmlFor="article">Артикул<RequiredMark/></Label>
    <Input id="article" required/>
   </DialogContent>
  </Dialog>);

  const marks=screen.getAllByRole("img",{name:"Обязательное поле"});
  expect(marks).toHaveLength(2);
  marks.forEach(mark=>expect(mark).toHaveAttribute("tabindex","-1"));
  await waitFor(()=>expect(screen.getByRole("textbox",{name:/Категория/})).toHaveFocus());
  expect(marks[0]).not.toHaveFocus();
  expect(screen.queryByRole("tooltip")).not.toBeInTheDocument();
 });
});
