// @vitest-environment jsdom
import { afterEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { CommandForm } from "@/components/tasks/detail/command-dialog";
const toastError = vi.hoisted(() => vi.fn());
vi.mock("@/lib/toast", () => ({toast: {error: toastError, success: vi.fn(), warning: vi.fn()}}));

afterEach(() => { cleanup(); toastError.mockClear(); });

describe("Shared right-side task action form", () => {
  it("prefills current task values and submits changes", async () => {
    const onSubmit = vi.fn(async () => undefined);
    render(<CommandForm fields={[
      {name:"ld_article",label:"Артикул",type:"text",defaultValue:"LD-123"},
      {name:"description",label:"Описание",type:"textarea",defaultValue:"Исходное описание"},
    ]} onSubmit={onSubmit} onCancel={vi.fn()} focusField="ld_article" />);
    expect(screen.getByRole("textbox",{name:"Артикул"})).toHaveValue("LD-123");
    fireEvent.change(screen.getByRole("textbox",{name:"Артикул"}),{target:{value:"LD-124"}});
    fireEvent.click(screen.getByRole("button",{name:"Подтвердить"}));
    await waitFor(()=>expect(onSubmit).toHaveBeenCalledWith({ld_article:"LD-124",description:"Исходное описание"}));
  });

  it("does not submit incomplete required fields", async () => {
    const onSubmit=vi.fn(async()=>undefined);
    render(<CommandForm fields={[{name:"reason",label:"Причина",type:"textarea",required:true}]}
      onSubmit={onSubmit} onCancel={vi.fn()} />);
    fireEvent.click(screen.getByRole("button",{name:"Подтвердить"}));
    expect(toastError).toHaveBeenCalledWith("Заполните поле «Причина»");
    expect(screen.queryByRole("alert")).not.toBeInTheDocument();
    expect(onSubmit).not.toHaveBeenCalled();
  });

  it("identifies the affected task in form validation and server errors",async()=>{
    const onSubmit=vi.fn(async()=>{throw new Error("Нет прав на изменение");});
    const {rerender}=render(<CommandForm taskNumber={42}
      fields={[{name:"reason",label:"Причина",type:"textarea",required:true}]}
      onSubmit={onSubmit} onCancel={vi.fn()}/>);
    fireEvent.click(screen.getByRole("button",{name:"Подтвердить"}));
    expect(toastError).toHaveBeenCalledWith("Заявка №42: Заполните поле «Причина»");
    expect(onSubmit).not.toHaveBeenCalled();
    rerender(<CommandForm taskNumber={42}
      fields={[{name:"reason",label:"Причина",type:"textarea",required:true}]}
      onSubmit={onSubmit} onCancel={vi.fn()}/>);
    fireEvent.change(screen.getByRole("textbox",{name:/Причина/}),{target:{value:"Проверка"}});
    fireEvent.click(screen.getByRole("button",{name:"Подтвердить"}));
    await waitFor(()=>expect(toastError).toHaveBeenCalledWith("Заявка №42: Нет прав на изменение"));
  });

  it("keeps the form open and shows a server error", async () => {
    const onSubmit=vi.fn(async()=>{throw new Error("Недостаточно прав");});
    render(<CommandForm fields={[{name:"ld_article",label:"Артикул",type:"text",defaultValue:"LD-123"}]}
      onSubmit={onSubmit} onCancel={vi.fn()} />);
    fireEvent.click(screen.getByRole("button",{name:"Подтвердить"}));
    await waitFor(() => expect(toastError).toHaveBeenCalledWith("Недостаточно прав"));
    expect(screen.queryByRole("alert")).not.toBeInTheDocument();
    expect(screen.getByRole("textbox",{name:"Артикул"})).toHaveValue("LD-123");
  });
});
