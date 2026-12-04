// @vitest-environment jsdom
import { afterEach, describe, expect, it, vi } from "vitest";
import { act, cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { TaskArticleEditor } from "@/components/tasks/detail/task-article-editor";
const toastError=vi.hoisted(()=>vi.fn());
vi.mock("@/lib/toast",()=>({toast:{error:toastError,success:vi.fn(),warning:vi.fn()}}));

afterEach(()=>{cleanup();toastError.mockClear();});

describe("Inline task article editor",()=>{
 it("replaces disabled save/cancel buttons with an inline spinner during an in-flight save",async()=>{
  let resolveSave!:()=>void;
  const onSave=vi.fn((_value:string)=>new Promise<void>(resolve=>{resolveSave=resolve;}));
  render(<TaskArticleEditor value="OLD" editable onSave={onSave}/>);
  fireEvent.click(screen.getByRole("button",{name:"Редактировать поле «Артикул»"}));
  const input=screen.getByRole("textbox",{name:"Артикул товара"});
  fireEvent.change(input,{target:{value:"NEW"}});
  fireEvent.click(screen.getByRole("button",{name:"Сохранить"}));
  expect(onSave).toHaveBeenCalledWith("NEW");
  expect(input).toBeDisabled();
  expect(input).toHaveAttribute("aria-busy","true");
  expect(screen.getByRole("status",{name:"Сохранение артикула"})).toBeInTheDocument();
  expect(screen.queryByRole("button",{name:"Сохранить"})).not.toBeInTheDocument();
  expect(screen.queryByRole("button",{name:"Отмена"})).not.toBeInTheDocument();
  await act(async()=>{resolveSave();});
  expect(screen.queryByRole("status",{name:"Сохранение артикула"})).not.toBeInTheDocument();
  expect(screen.getByText("OLD")).toBeInTheDocument();
 });
 it("edits the existing article in a text input and saves on Enter",async()=>{
  const onSave=vi.fn(async (_value:string)=>undefined);
  render(<TaskArticleEditor value="OLD-123" editable onSave={onSave}/>);
  expect(screen.getByText("OLD-123")).toBeInTheDocument();
  fireEvent.click(screen.getByRole("button",{name:"Редактировать поле «Артикул»"}));
  const input=screen.getByRole("textbox",{name:"Артикул товара"});
  expect(input).toHaveValue("OLD-123");
  fireEvent.change(input,{target:{value:" NEW-456 "}});
  fireEvent.keyDown(input,{key:"Enter"});
  await waitFor(()=>expect(onSave).toHaveBeenCalledWith("NEW-456"));
  await waitFor(()=>expect(screen.queryByRole("textbox",{name:"Артикул товара"})).not.toBeInTheDocument());
 });
 it("cancels without saving or losing the existing article",()=>{
  const onSave=vi.fn(async (_value:string)=>undefined);
  render(<TaskArticleEditor value="ORIGINAL" editable onSave={onSave}/>);
  fireEvent.click(screen.getByRole("button",{name:"Редактировать поле «Артикул»"}));
  fireEvent.change(screen.getByRole("textbox",{name:"Артикул товара"}),{target:{value:"UNSAVED"}});
  fireEvent.click(screen.getByRole("button",{name:"Отмена"}));
  expect(screen.getByText("ORIGINAL")).toBeInTheDocument();
  expect(onSave).not.toHaveBeenCalled();
 });
 it("preserves the draft when the server rejects a stale article update",async()=>{
  const onSave=vi.fn(async (_value:string):Promise<void>=>{throw new Error("Version conflict");});
  render(<TaskArticleEditor value="CURRENT" editable onSave={onSave}/>);
  fireEvent.click(screen.getByRole("button",{name:"Редактировать поле «Артикул»"}));
  fireEvent.change(screen.getByRole("textbox",{name:"Артикул товара"}),{target:{value:"DRAFT"}});
  fireEvent.click(screen.getByRole("button",{name:"Сохранить"}));
  await waitFor(()=>expect(toastError).toHaveBeenCalledWith("Version conflict"));
  expect(screen.queryByRole("alert")).not.toBeInTheDocument();
  expect(screen.getByRole("textbox",{name:"Артикул товара"})).toHaveValue("DRAFT");
  expect(screen.getByRole("button",{name:"Сохранить"})).toBeEnabled();
  expect(screen.queryByRole("status")).not.toBeInTheDocument();
 });
 it("retains original form behavior for an empty value and unchanged edits",async()=>{
  const onSave=vi.fn(async (_value:string)=>undefined);
  render(<TaskArticleEditor value="ABC" editable onSave={onSave}/>);
  fireEvent.click(screen.getByRole("button",{name:"Редактировать поле «Артикул»"}));
  fireEvent.change(screen.getByRole("textbox",{name:"Артикул товара"}),{target:{value:""}});
  fireEvent.click(screen.getByRole("button",{name:"Сохранить"}));
  await waitFor(()=>expect(onSave).toHaveBeenCalledWith(""));
 });
 it("does not display edit controls without permission and disables editing while another save runs",()=>{
  const onSave=vi.fn(async (_value:string)=>undefined);
  const {rerender}=render(<TaskArticleEditor value="123" editable={false} onSave={onSave}/>);
  expect(screen.queryByRole("button",{name:"Редактировать поле «Артикул»"})).not.toBeInTheDocument();
  rerender(<TaskArticleEditor value="123" editable disabled onSave={onSave}/>);
  expect(screen.getByRole("button",{name:"Редактировать поле «Артикул»"})).toBeDisabled();
 });
});
