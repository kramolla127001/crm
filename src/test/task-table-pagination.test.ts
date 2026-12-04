import {describe,expect,it} from "vitest";
import {
 TASK_TABLE_PAGE_SIZE,getTaskTablePageCount,clampTaskTablePage,taskTablePageItems,
} from "@/lib/task-table-pagination";

describe("Task table page calculations",()=>{
 it("uses twenty rows per page and one page for empty results",()=>{
  expect(TASK_TABLE_PAGE_SIZE).toBe(20);
  expect(getTaskTablePageCount(0)).toBe(1);
  expect(getTaskTablePageCount(1)).toBe(1);
  expect(getTaskTablePageCount(20)).toBe(1);
  expect(getTaskTablePageCount(21)).toBe(2);
  expect(getTaskTablePageCount(47)).toBe(3);
  expect(getTaskTablePageCount(200)).toBe(10);
 });
 it("clamps out-of-range pages after deletion or filtering",()=>{
  expect(clampTaskTablePage(5,2)).toBe(2);
  expect(clampTaskTablePage(-12,3)).toBe(1);
  expect(clampTaskTablePage(NaN,3)).toBe(1);
  expect(clampTaskTablePage(2.8,4)).toBe(2);
 });
 it("shows all page numbers when the table has few pages",()=>{
  expect(taskTablePageItems(1,1)).toEqual([1]);
  expect(taskTablePageItems(2,5)).toEqual([1,2,3,4,5]);
 });
 it("shows current and neighboring page numbers with ellipses for larger lists",()=>{
  expect(taskTablePageItems(1,10)).toEqual([1,2,3,"ellipsis",10]);
  expect(taskTablePageItems(5,10)).toEqual([1,"ellipsis",4,5,6,"ellipsis",10]);
  expect(taskTablePageItems(9,10)).toEqual([1,"ellipsis",8,9,10]);
  expect(taskTablePageItems(5,8)).toEqual([1,"ellipsis",4,5,6,7,8]);
 });
 it("bridges one missing page with a number instead of an unnecessary ellipsis",()=>{
  expect(taskTablePageItems(4,8)).toEqual([1,2,3,4,5,"ellipsis",8]);
 });
});
