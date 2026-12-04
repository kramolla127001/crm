// @vitest-environment jsdom
import {afterEach,describe,expect,it,vi} from "vitest";
import {cleanup,fireEvent,render,screen} from "@testing-library/react";
import {KanbanScrollSettings} from "@/components/layout/kanban-scroll-settings";
import {isKanbanPageScroll,normalizeKanbanScrollMode} from "@/lib/kanban-scroll-mode";

afterEach(()=>{cleanup();vi.clearAllMocks();});

describe("Per-user Kanban scrolling preference",()=>{
 it("defaults to independent column scroll for unknown and legacy profiles",()=>{
  expect(normalizeKanbanScrollMode(undefined)).toBe("columns");
  expect(normalizeKanbanScrollMode("invalid")).toBe("columns");
  expect(normalizeKanbanScrollMode("page")).toBe("page");
 });
 it("only makes Kanban use page scrolling; table and other workspaces stay fixed",()=>{
  expect(isKanbanPageScroll(true,"kanban","page")).toBe(true);
  expect(isKanbanPageScroll(true,"kanban","columns")).toBe(false);
  expect(isKanbanPageScroll(true,"table","page")).toBe(false);
  expect(isKanbanPageScroll(false,"kanban","page")).toBe(false);
 });
 it("offers both modes in the profile settings with the stored mode selected",()=>{
  const onChange=vi.fn();
  render(<KanbanScrollSettings mode="columns" onChange={onChange}/>);
  expect(screen.getByRole("radio",{name:"Прокрутка каждой колонки"})).toBeChecked();
  expect(screen.getByRole("radio",{name:"Прокрутка всей страницы"})).not.toBeChecked();
  fireEvent.click(screen.getByRole("radio",{name:"Прокрутка всей страницы"}));
  expect(onChange).toHaveBeenCalledWith("page");
 });
 it("keeps the selected mode stable and blocks changes while saving",()=>{
  const onChange=vi.fn();
  render(<KanbanScrollSettings mode="page" onChange={onChange} disabled/>);
  expect(screen.getByRole("radio",{name:"Прокрутка всей страницы"})).toBeChecked();
  expect(screen.getByRole("radio",{name:"Прокрутка каждой колонки"})).toBeDisabled();
  fireEvent.click(screen.getByRole("radio",{name:"Прокрутка каждой колонки"}));
  expect(onChange).not.toHaveBeenCalled();
 });
});
