// @vitest-environment jsdom
import { afterEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen } from "@testing-library/react";
import { DetailRow } from "@/components/tasks/detail/detail-row";
import { TaskEditPanel } from "@/components/tasks/detail/task-edit-panel";

afterEach(cleanup);

describe("Task information inline editing", () => {
  it("shows an edit pencil only for fields with allowed actions", () => {
    const onEdit=vi.fn();
    render(<dl>
      <DetailRow title="Артикул" onEdit={onEdit}>LD-321</DetailRow>
      <DetailRow title="Категория">Фотографии</DetailRow>
    </dl>);
    fireEvent.click(screen.getByRole("button",{name:"Редактировать поле «Артикул»"}));
    expect(onEdit).toHaveBeenCalledOnce();
    expect(screen.queryByRole("button",{name:"Редактировать поле «Категория»"})).not.toBeInTheDocument();
  });

  it("opens a side editor with a focused field, save and cancel controls", () => {
    const onClose=vi.fn();
    render(<TaskEditPanel title="Изменить заявку" fieldLabel="Артикул"
      focusField="ld_article" fields={[{name:"ld_article",label:"Артикул",type:"text",defaultValue:"LD-321"}]}
      onClose={onClose} onSubmit={vi.fn(async()=>undefined)}/>);
    expect(screen.getByText("Редактирование заявки")).toBeInTheDocument();
    expect(screen.getByRole("textbox",{name:"Артикул"})).toHaveValue("LD-321");
    expect(screen.getByRole("button",{name:"Сохранить"})).toBeInTheDocument();
    fireEvent.click(screen.getByRole("button",{name:"Закрыть панель редактирования"}));
    expect(onClose).toHaveBeenCalledOnce();
  });
});
