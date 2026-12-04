// @vitest-environment jsdom
import { afterEach, describe, expect, it, vi } from "vitest";
import { act, cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { TaskProductUrl } from "@/components/tasks/detail/task-product-url";
const toastError=vi.hoisted(()=>vi.fn());
vi.mock("@/lib/toast",()=>({toast:{error:toastError,success:vi.fn(),warning:vi.fn()}}));

afterEach(()=>{cleanup();toastError.mockClear();});

describe("Inline product link editing in task modal", () => {
 it("replaces disabled save/cancel buttons with an inline spinner during an in-flight save",async()=>{
  let resolveSave!:()=>void;
  const onSave=vi.fn((_value:string)=>new Promise<void>(resolve=>{resolveSave=resolve;}));
  render(<TaskProductUrl value="https://example.com/old" editable onSave={onSave}/>);
  fireEvent.click(screen.getByRole("button",{name:"Редактировать поле «Ссылка на товар»"}));
  const input=screen.getByRole("textbox",{name:"Ссылка на товар"});
  fireEvent.change(input,{target:{value:"https://example.com/new"}});
  fireEvent.click(screen.getByRole("button",{name:"Сохранить"}));
  expect(onSave).toHaveBeenCalledWith("https://example.com/new");
  expect(input).toBeDisabled();
  expect(input).toHaveAttribute("aria-busy","true");
  expect(screen.getByRole("status",{name:"Сохранение ссылки на товар"})).toBeInTheDocument();
  expect(screen.queryByRole("button",{name:"Сохранить"})).not.toBeInTheDocument();
  expect(screen.queryByRole("button",{name:"Отмена"})).not.toBeInTheDocument();
  await act(async()=>{resolveSave();});
  expect(screen.queryByRole("status",{name:"Сохранение ссылки на товар"})).not.toBeInTheDocument();
  expect(screen.getByRole("link",{name:"Открыть товар"})).toBeInTheDocument();
 });
 it("keeps the external link and edits it inline instead of opening the details rail", async () => {
  const onSave = vi.fn(async (_value: string) => undefined);
  render(<TaskProductUrl value="https://example.com/old" editable onSave={onSave}/>);
  const existingLink=screen.getByRole("link", {name:"Открыть товар"});
  expect(existingLink).toHaveAttribute("href","https://example.com/old");
  expect(existingLink).toHaveAttribute("target","_blank");
  fireEvent.click(screen.getByRole("button",{name:"Редактировать поле «Ссылка на товар»"}));
  const input=screen.getByRole("textbox",{name:"Ссылка на товар"});
  expect(input).toHaveAttribute("type","url");
  expect(input).toHaveValue("https://example.com/old");
  expect(screen.queryByRole("link",{name:"Открыть товар"})).not.toBeInTheDocument();
  fireEvent.change(input,{target:{value:"https://example.com/new?x=1"}});
  fireEvent.click(screen.getByRole("button",{name:"Сохранить"}));
  await waitFor(()=>expect(onSave).toHaveBeenCalledWith("https://example.com/new?x=1"));
  await waitFor(()=>expect(screen.queryByRole("textbox",{name:"Ссылка на товар"})).not.toBeInTheDocument());
 });

 it("cancels inline edits and preserves the original external link", () => {
  const onSave=vi.fn(async (_value:string)=>undefined);
  render(<TaskProductUrl value="https://example.com/original" editable onSave={onSave}/>);
  fireEvent.click(screen.getByRole("button",{name:"Редактировать поле «Ссылка на товар»"}));
  fireEvent.change(screen.getByRole("textbox",{name:"Ссылка на товар"}),{target:{value:"https://example.com/changed"}});
  fireEvent.click(screen.getByRole("button",{name:"Отмена"}));
  expect(screen.getByRole("link",{name:"Открыть товар"})).toHaveAttribute("href","https://example.com/original");
  expect(onSave).not.toHaveBeenCalled();
 });

 it("rejects invalid URL schemes locally without submitting", () => {
  const onSave=vi.fn(async (_value:string)=>undefined);
  render(<TaskProductUrl value={null} editable onSave={onSave}/>);
  fireEvent.click(screen.getByRole("button",{name:"Редактировать поле «Ссылка на товар»"}));
  fireEvent.change(screen.getByRole("textbox",{name:"Ссылка на товар"}),{target:{value:"javascript:alert(1)"}});
  fireEvent.click(screen.getByRole("button",{name:"Сохранить"}));
  expect(screen.getByRole("alert")).toHaveTextContent("http:// или https://");
  expect(onSave).not.toHaveBeenCalled();
  fireEvent.change(screen.getByRole("textbox",{name:"Ссылка на товар"}),{target:{value:"https://"}});
  fireEvent.click(screen.getByRole("button",{name:"Сохранить"}));
  expect(screen.getByRole("alert")).toHaveTextContent("корректную ссылку");
  expect(onSave).not.toHaveBeenCalled();
 });

 it("allows an empty URL to clear an existing product link", async () => {
  const onSave=vi.fn(async (_value:string)=>undefined);
  render(<TaskProductUrl value="https://example.com/remove" editable onSave={onSave}/>);
  fireEvent.click(screen.getByRole("button",{name:"Редактировать поле «Ссылка на товар»"}));
  fireEvent.change(screen.getByRole("textbox",{name:"Ссылка на товар"}),{target:{value:"   "}});
  fireEvent.click(screen.getByRole("button",{name:"Сохранить"}));
  await waitFor(()=>expect(onSave).toHaveBeenCalledWith(""));
 });

 it("keeps the draft visible when the server update fails", async () => {
  const onSave=vi.fn(async (_value:string):Promise<void>=>{throw new Error("Конфликт версии заявки");});
  render(<TaskProductUrl value="https://example.com/old" editable onSave={onSave}/>);
  fireEvent.click(screen.getByRole("button",{name:"Редактировать поле «Ссылка на товар»"}));
  fireEvent.change(screen.getByRole("textbox",{name:"Ссылка на товар"}),{target:{value:"https://example.com/new"}});
  fireEvent.click(screen.getByRole("button",{name:"Сохранить"}));
  await waitFor(()=>expect(toastError).toHaveBeenCalledWith("Конфликт версии заявки"));
  expect(screen.queryByRole("alert")).not.toBeInTheDocument();
  expect(screen.getByRole("textbox",{name:"Ссылка на товар"})).toHaveValue("https://example.com/new");
  expect(screen.getByRole("button",{name:"Сохранить"})).toBeEnabled();
  expect(screen.queryByRole("status")).not.toBeInTheDocument();
 });

 it("hides editing without permission and supports Enter to save", async () => {
  const onSave=vi.fn(async (_value:string)=>undefined);
  const {rerender}=render(<TaskProductUrl value={null} editable={false} onSave={onSave}/>);
  expect(screen.getByText("—")).toBeInTheDocument();
  expect(screen.queryByRole("button",{name:"Редактировать поле «Ссылка на товар»"})).not.toBeInTheDocument();
  rerender(<TaskProductUrl value={null} editable onSave={onSave}/>);
  fireEvent.click(screen.getByRole("button",{name:"Редактировать поле «Ссылка на товар»"}));
  const input=screen.getByRole("textbox",{name:"Ссылка на товар"});
  fireEvent.change(input,{target:{value:"https://example.com/item"}});
  fireEvent.keyDown(input,{key:"Enter"});
  await waitFor(()=>expect(onSave).toHaveBeenCalledWith("https://example.com/item"));
 });
});
