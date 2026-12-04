// @vitest-environment jsdom
import {useState} from "react";
import {afterEach,describe,expect,it} from "vitest";
import {cleanup,fireEvent,render,screen} from "@testing-library/react";
import {TaskQuickTags} from "@/components/tasks/task-quick-tags";
import type {TaskQuickSelection} from "@/lib/task-quick-filters";
afterEach(cleanup);

function Example(){
 const [selected,setSelected]=useState<TaskQuickSelection|undefined>();
 return <TaskQuickTags value={selected} myTurnCount={4} overdueCount={2}
  onChange={setSelected}/>;
}
describe("Task list quick-status tags",()=>{
 it("renders only actionable counters, never the overall request count",()=>{
  const view=render(<Example/>);
  expect(screen.getAllByRole("button")).toHaveLength(2);
  expect(view.container).toHaveTextContent("Ваш ход: 4");
  expect(view.container).toHaveTextContent("Просрочено: 2");
  expect(view.container).not.toHaveTextContent("из ");
 });
 it("selects either filter or both and deselects them independently",()=>{
  render(<Example/>);
  const myTurn=screen.getByRole("button",{name:/Ваш ход: 4/});
  const overdue=screen.getByRole("button",{name:/Просрочено: 2/});
  expect(myTurn).toHaveAttribute("aria-pressed","false");
  expect(overdue).toHaveAttribute("aria-pressed","false");
  fireEvent.click(myTurn);
  expect(myTurn).toHaveAttribute("aria-pressed","true");
  expect(overdue).toHaveAttribute("aria-pressed","false");
  fireEvent.click(overdue);
  expect(myTurn).toHaveAttribute("aria-pressed","true");
  expect(overdue).toHaveAttribute("aria-pressed","true");
  fireEvent.click(myTurn);
  expect(myTurn).toHaveAttribute("aria-pressed","false");
  expect(overdue).toHaveAttribute("aria-pressed","true");
  fireEvent.click(overdue);
  expect(myTurn).toHaveAttribute("aria-pressed","false");
  expect(overdue).toHaveAttribute("aria-pressed","false");
  fireEvent.click(overdue);
  fireEvent.click(myTurn);
  expect(myTurn).toHaveAttribute("aria-pressed","true");
  expect(overdue).toHaveAttribute("aria-pressed","true");
  fireEvent.click(overdue);
  expect(myTurn).toHaveAttribute("aria-pressed","true");
  expect(overdue).toHaveAttribute("aria-pressed","false");
 });
 it("uses a straight full-width 1px underline beneath selected tags",()=>{
  render(<Example/>);
  const myTurn=screen.getByRole("button",{name:/Ваш ход: 4/});
  const overdue=screen.getByRole("button",{name:/Просрочено: 2/});
  expect(myTurn.className).not.toContain("after:bg-primary");
  expect(overdue.className).not.toContain("after:bg-tone-danger");
  fireEvent.click(myTurn);
  fireEvent.click(overdue);
  expect(myTurn).toHaveClass(
   "after:-bottom-[5px]","after:-left-[3px]","after:-right-[3px]",
   "after:h-px","after:bg-primary",
  );
  expect(overdue).toHaveClass(
   "after:-bottom-[5px]","after:-left-[3px]","after:-right-[3px]",
   "after:h-px","after:bg-tone-danger",
  );
  expect(myTurn.className).not.toContain("after:rounded-full");
  expect(overdue.className).not.toContain("after:rounded-full");
  expect(myTurn.className).not.toContain("after:[clip-path:");
  expect(overdue.className).not.toContain("after:[clip-path:");
  expect(myTurn.className).not.toContain("ring-1");
  expect(overdue.className).not.toContain("ring-1");
  expect(myTurn.className).not.toContain("bg-primary/20");
  expect(overdue.className).not.toContain("bg-tone-danger/20");
 });
 it("keeps zero-value tags available and keyboard-accessible",()=>{
  render(<TaskQuickTags myTurnCount={0} overdueCount={0} value={undefined}
   onChange={()=>{}}/>);
  expect(screen.getAllByRole("button")).toHaveLength(2);
  expect(screen.getByRole("button",{name:/Ваш ход: 0/})).toBeEnabled();
  expect(screen.getByRole("button",{name:/Просрочено: 0/})).toBeEnabled();
 });
});
