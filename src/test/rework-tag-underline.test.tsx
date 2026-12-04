// @vitest-environment jsdom
import {afterEach,describe,expect,it} from "vitest";
import {cleanup,render,screen} from "@testing-library/react";
import {ReworkTag,ReviewStatusBadges} from "@/components/common";

afterEach(cleanup);

describe("Active task rework status in the stage modal",()=>{
 it("underlines the active rework badge without a dark surrounding zone",()=>{
  const {container}=render(<ReworkTag current underline/>);
  expect(screen.getByRole("status",{name:"На доработке"})).toBeInTheDocument();
  const zone=container.querySelector("[data-current-task-status]");
  expect(zone).toHaveClass("after:h-px","after:bg-tone-danger","after:-left-[3px]","after:-right-[3px]");
  expect(zone?.className).not.toContain("after:rounded-full");
  expect(zone).not.toHaveClass("bg-muted/70","dark:bg-muted","px-[10px]","py-[8px]");
  expect(zone).not.toHaveClass("border","rounded-[10px]");
 });
 it("does not underline the tag in the table or earlier stages",()=>{
  const {container,rerender}=render(<ReworkTag current/>);
  expect(container.querySelector("[data-current-task-status]")).not.toHaveClass("after:h-px");
  expect(container.querySelector("[data-current-task-status]")).toHaveClass("dark:bg-muted");
  rerender(<ReworkTag/>);
  expect(container.querySelector("[data-current-task-status]")).toBeNull();
  rerender(<ReviewStatusBadges status="rework"/>);
  expect(container.querySelector("[data-current-task-status]")).not.toHaveClass("after:h-px");
 });
});
