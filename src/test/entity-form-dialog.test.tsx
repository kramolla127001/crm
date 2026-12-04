// @vitest-environment jsdom
import { afterEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen } from "@testing-library/react";
import { EntityFormDialog } from "@/components/ui/entity-form-dialog";

afterEach(cleanup);

describe("EntityFormDialog", () => {
  it("renders a centered accessible modal with its fields and footer actions", () => {
    const onOpenChange = vi.fn();
    render(
      <EntityFormDialog
        open
        onOpenChange={onOpenChange}
        title="Новый сотрудник"
        description="Создание учётной записи"
        footer={<button type="button">Создать</button>}
      >
        <label>Имя<input aria-label="Имя" /></label>
      </EntityFormDialog>,
    );

    expect(screen.getByRole("dialog", { name: "Новый сотрудник" })).toBeInTheDocument();
    expect(screen.getByText("Создание учётной записи")).toBeInTheDocument();
    expect(screen.getByRole("textbox", { name: "Имя" })).toBeInTheDocument();
    expect(screen.getByRole("button", { name: "Создать" })).toBeInTheDocument();
    fireEvent.click(screen.getByRole("button", { name: "Close" }));
    expect(onOpenChange).toHaveBeenCalledWith(false);
  });

  it("blocks closing while the object is saving", () => {
    const onOpenChange = vi.fn();
    render(
      <EntityFormDialog
        open busy
        onOpenChange={onOpenChange}
        title="Новая категория"
        description="Настройки категории"
        footer={<button type="button" disabled>Сохранение</button>}
      >
        <input aria-label="Категория" />
      </EntityFormDialog>,
    );
    fireEvent.click(screen.getByRole("button", { name: "Close" }));
    expect(onOpenChange).not.toHaveBeenCalled();
  });
});
