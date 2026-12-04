// @vitest-environment jsdom
import { afterEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { TaskDescription } from "@/components/tasks/detail/task-description";
const toastError=vi.hoisted(()=>vi.fn());
vi.mock("@/lib/toast",()=>({toast:{error:toastError,success:vi.fn(),warning:vi.fn()}}));

afterEach(()=>{cleanup();toastError.mockClear();});

describe("Task description editing inside the task modal", () => {
 it("shows a comment-style textarea in place of the description, without opening a side editor", async () => {
  const onSave=vi.fn(async (_description: string) => undefined);
  render(<TaskDescription value="Первоначальный текст" editable onSave={onSave} />);
  expect(screen.queryByRole("textbox", {name:"Описание заявки"})).not.toBeInTheDocument();
  fireEvent.click(screen.getByRole("button", {name:"Редактировать поле «Описание»"}));
  const input=screen.getByRole("textbox", {name:"Описание заявки"});
  expect(input.tagName).toBe("TEXTAREA");
  expect(input).toHaveValue("Первоначальный текст");
  fireEvent.change(input, {target:{value:"Изменённое описание\nВторая строка"}});
  fireEvent.click(screen.getByRole("button", {name:"Сохранить"}));
  await waitFor(() => expect(onSave).toHaveBeenCalledWith("Изменённое описание\nВторая строка"));
  await waitFor(() => expect(screen.queryByRole("textbox", {name:"Описание заявки"})).not.toBeInTheDocument());
 });

 it("hides both buttons and shows an inline spinner while the description is being saved", async () => {
  let resolveSave: (() => void) | undefined;
  const onSave=vi.fn(() => new Promise<void>(resolve=>{resolveSave=resolve;}));
  render(<TaskDescription value="Исходное описание" editable onSave={onSave} />);
  fireEvent.click(screen.getByRole("button",{name:"Редактировать поле «Описание»"}));
  const textarea=screen.getByRole("textbox",{name:"Описание заявки"});
  fireEvent.change(textarea,{target:{value:"Новое описание"}});
  fireEvent.click(screen.getByRole("button",{name:"Сохранить"}));
  expect(onSave).toHaveBeenCalledOnce();
  expect(textarea).toHaveAttribute("aria-busy","true");
  expect(textarea).toBeDisabled();
  expect(screen.getByRole("status",{name:"Сохранение описания"})).toBeInTheDocument();
  expect(screen.queryByRole("button",{name:"Сохранить"})).not.toBeInTheDocument();
  expect(screen.queryByRole("button",{name:"Отмена"})).not.toBeInTheDocument();
  fireEvent.keyDown(textarea,{key:"Enter",ctrlKey:true});
  expect(onSave).toHaveBeenCalledOnce();
  resolveSave?.();
  await waitFor(()=>expect(screen.queryByRole("status",{name:"Сохранение описания"})).not.toBeInTheDocument());
  expect(screen.queryByRole("textbox",{name:"Описание заявки"})).not.toBeInTheDocument();
 });

 it("restores the action buttons after a failed save and keeps the draft", async () => {
  let rejectSave: ((cause:Error) => void) | undefined;
  const onSave=vi.fn(() => new Promise<void>((_,reject)=>{rejectSave=reject;}));
  render(<TaskDescription value="Описание до ошибки" editable onSave={onSave}/>);
  fireEvent.click(screen.getByRole("button",{name:"Редактировать поле «Описание»"}));
  fireEvent.change(screen.getByRole("textbox",{name:"Описание заявки"}),
   {target:{value:"Сохранить после ошибки"}});
  fireEvent.click(screen.getByRole("button",{name:"Сохранить"}));
  expect(screen.getByRole("status",{name:"Сохранение описания"})).toBeInTheDocument();
  rejectSave?.(new Error("Ошибка сети"));
  await waitFor(()=>expect(toastError).toHaveBeenCalledWith("Ошибка сети"));
  expect(screen.queryByRole("status",{name:"Сохранение описания"})).not.toBeInTheDocument();
  expect(screen.getByRole("button",{name:"Сохранить"})).toBeEnabled();
  expect(screen.getByRole("button",{name:"Отмена"})).toBeEnabled();
  expect(screen.getByRole("textbox",{name:"Описание заявки"}))
   .toHaveValue("Сохранить после ошибки");
 });

 it("cancels changes without submitting and restores the original text", () => {
  const onSave=vi.fn(async (_description: string) => undefined);
  render(<TaskDescription value="Исходное описание" editable onSave={onSave} />);
  fireEvent.click(screen.getByRole("button", {name:"Редактировать поле «Описание»"}));
  fireEvent.change(screen.getByRole("textbox", {name:"Описание заявки"}), {target:{value:"Отменённый текст"}});
  fireEvent.click(screen.getByRole("button", {name:"Отмена"}));
  expect(screen.getByText("Исходное описание")).toBeInTheDocument();
  expect(onSave).not.toHaveBeenCalled();
 });

 it("retains the draft and shows an error if the server rejects the update", async () => {
  const onSave=vi.fn(async (_description: string): Promise<void> => {throw new Error("Версия заявки устарела");});
  render(<TaskDescription value="Старая версия" editable onSave={onSave} />);
  fireEvent.click(screen.getByRole("button", {name:"Редактировать поле «Описание»"}));
  fireEvent.change(screen.getByRole("textbox", {name:"Описание заявки"}), {target:{value:"Не потерять черновик"}});
  fireEvent.click(screen.getByRole("button", {name:"Сохранить"}));
  await waitFor(()=>expect(toastError).toHaveBeenCalledWith("Версия заявки устарела"));
  expect(screen.queryByRole("alert")).not.toBeInTheDocument();
  expect(screen.getByRole("textbox", {name:"Описание заявки"})).toHaveValue("Не потерять черновик");
 });

 it("does not offer editing without permission, including for empty descriptions", () => {
  const onSave=vi.fn(async (_description: string) => undefined);
  render(<TaskDescription value={null} editable={false} onSave={onSave} />);
  expect(screen.getByText("Описание не заполнено")).toBeInTheDocument();
  expect(screen.queryByRole("button", {name:"Редактировать поле «Описание»"})).not.toBeInTheDocument();
  expect(screen.queryByRole("textbox", {name:"Описание заявки"})).not.toBeInTheDocument();
 });

 it("supports clearing the description and saving with Ctrl+Enter", async () => {
  const onSave=vi.fn(async (_description: string) => undefined);
  render(<TaskDescription value="Текст для удаления" editable onSave={onSave} />);
  fireEvent.click(screen.getByRole("button", {name:"Редактировать поле «Описание»"}));
  const textarea=screen.getByRole("textbox", {name:"Описание заявки"});
  fireEvent.change(textarea, {target:{value:""}});
  fireEvent.keyDown(textarea, {key:"Enter",ctrlKey:true});
  await waitFor(() => expect(onSave).toHaveBeenCalledWith(""));
 });
});
