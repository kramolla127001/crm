// @vitest-environment jsdom
import {afterEach,describe,expect,it,vi} from "vitest";
import {cleanup,fireEvent,render,screen} from "@testing-library/react";
import {StageHandoffButton} from "@/components/tasks/detail/stage-handoff-button";

afterEach(cleanup);

describe("Stage handoff button",()=>{
 it.each(["Отправить на проверку","Отправить на повторную проверку",
          "Передать креатору","Завершить тестирование"])(
 "uses LD LATTE primary theme tokens for %s",title=>{
  const onClick=vi.fn();
  render(<StageHandoffButton onClick={onClick}>{title}</StageHandoffButton>);
  const button=screen.getByRole("button",{name:title});
  expect(button).toHaveClass("bg-primary","border-primary","text-primary-foreground","hover:bg-accent-hover");
  fireEvent.click(button);
  expect(onClick).toHaveBeenCalledOnce();
 });
 it.each(["Отправить на проверку","Отправить на повторную проверку",
          "Передать креатору","Завершить тестирование"])(
 "renders a disabled handoff without an explanatory paragraph for %s",title=>{
  const onClick=vi.fn();
  const {container}=render(<StageHandoffButton onClick={onClick} disabled>{title}</StageHandoffButton>);
  const button=screen.getByRole("button",{name:title});
  expect(button).toBeDisabled();
  expect(container.querySelector("p")).toBeNull();
  expect(container.querySelectorAll("span")).toHaveLength(0);
  fireEvent.click(button);
  expect(onClick).not.toHaveBeenCalled();
 });
 it("does not run a handoff while uploads or a transition are pending",()=>{
  const onClick=vi.fn();
  render(<StageHandoffButton onClick={onClick} disabled>Завершить тестирование</StageHandoffButton>);
  const button=screen.getByRole("button",{name:"Завершить тестирование"});
  expect(button).toBeDisabled();
  fireEvent.click(button);
  expect(onClick).not.toHaveBeenCalled();
 });
});
