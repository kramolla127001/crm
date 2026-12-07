// @vitest-environment jsdom
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { cleanup, fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { CategoriesPanel } from "@/components/admin/categories-panel";
const toastError = vi.hoisted(() => vi.fn());
const permissionCheck = vi.hoisted(() => vi.fn((_actor:unknown,_key:string) => true));
vi.mock("@/lib/toast",()=>({toast:{error:toastError,success:vi.fn(),warning:vi.fn()}}));

const mocks = vi.hoisted(() => ({ deleteCategory: vi.fn<(...args: [string]) => Promise<void>>() }));

vi.mock("@/lib/api", async (importOriginal) => {
  const actual = await importOriginal<typeof import("@/lib/api")>();
  return { ...actual, deleteCategory: mocks.deleteCategory };
});

vi.mock("@/hooks/use-data", () => ({
  useCategories: () => ({
    isPending: false,
    error: null,
    refetch: vi.fn(),
    list: [{
      id: "category-1",
      name: "Фотографии",
      description: "Карточки товаров",
      instructions: "Загрузить референсы",
      deadline_days: 3,
      route: "testing",
      active: true,
    }],
  }),
}));
vi.mock("@/hooks/use-auth", () => ({
  useMe: () => ({ id: "admin-1", role: "superuser", permissions: [], active: true }),
}));
vi.mock("@/lib/permissions", () => ({ hasPermission: permissionCheck }));

beforeEach(() => {
 mocks.deleteCategory.mockReset();
 permissionCheck.mockImplementation((_actor:unknown,_key:string)=>true);
});
afterEach(()=>{cleanup();toastError.mockClear();});

const renderPanel = () => {
  const queryClient = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  render(
    <QueryClientProvider client={queryClient}>
      <CategoriesPanel />
    </QueryClientProvider>,
  );
};

describe("Administration categories table", () => {
  it("shows summary columns and opens category details by clicking the row", () => {
    renderPanel();

    expect(screen.getByRole("table")).toBeInTheDocument();
    expect(screen.getByRole("columnheader", { name: "Норматив" })).toBeInTheDocument();
    expect(screen.getByText("Карточки товаров")).toBeInTheDocument();
    expect(screen.queryByRole("button", { name: "Редактировать" })).not.toBeInTheDocument();

    const row = screen.getByRole("row", { name: "Редактировать категорию Фотографии" });
    fireEvent.click(row);

    expect(screen.getByRole("dialog", { name: "Редактирование категории" })).toBeInTheDocument();
    expect(screen.getByDisplayValue("Фотографии")).toBeInTheDocument();
    expect(screen.getByDisplayValue("Загрузить референсы")).toBeInTheDocument();
  });

  it("enforces field-scoped grants for the category editor and hides ungranted actions",()=>{
    permissionCheck.mockImplementation((_actor:unknown,key:string)=>["categories.view","categories.edit_name"].includes(key));
    renderPanel();
    expect(screen.queryByRole("button",{name:"Добавить категорию"})).not.toBeInTheDocument();
    const row=screen.getByRole("row",{name:"Редактировать категорию Фотографии"});
    fireEvent.click(row);
    expect(screen.getByRole("dialog",{name:"Редактирование категории"})).toBeInTheDocument();
    expect(screen.getByDisplayValue("Фотографии")).not.toBeDisabled();
    expect(screen.getByDisplayValue("Карточки товаров")).toBeDisabled();
    expect(screen.getByDisplayValue("Загрузить референсы")).toBeDisabled();
    expect(screen.queryByRole("button",{name:"Удалить"})).not.toBeInTheDocument();
    expect(screen.getByRole("button",{name:"Сохранить"})).toBeInTheDocument();
  });

  it("opens the modal with keyboard Enter on a focused row", () => {
    renderPanel();
    fireEvent.keyDown(screen.getByRole("row", { name: "Редактировать категорию Фотографии" }), {
      key: "Enter",
    });
    expect(screen.getByRole("dialog", { name: "Редактирование категории" })).toBeInTheDocument();
  });

  it("opens confirmation via row trash without opening the edit modal", () => {
    renderPanel();
    const row = screen.getByRole("row", { name: "Редактировать категорию Фотографии" });
    fireEvent.click(within(row).getByRole("button", { name: "Удалить категорию Фотографии" }));

    expect(screen.getByRole("alertdialog", { name: "Удалить категорию «Фотографии»?" })).toBeInTheDocument();
    expect(screen.queryByRole("dialog", { name: "Редактирование категории" })).not.toBeInTheDocument();
    fireEvent.click(screen.getByRole("button", { name: "Отмена" }));
    expect(mocks.deleteCategory).not.toHaveBeenCalled();
  });

  it("allows archiving a category through the editor and confirms before calling API", async () => {
    mocks.deleteCategory.mockResolvedValue(undefined);
    renderPanel();
    fireEvent.click(screen.getByRole("row", { name: "Редактировать категорию Фотографии" }));
    expect(screen.getByRole("dialog", { name: "Редактирование категории" })).toBeInTheDocument();

    fireEvent.click(screen.getByRole("button", { name: /^Удалить$/ }));
    expect(mocks.deleteCategory).not.toHaveBeenCalled();
    expect(screen.getByRole("alertdialog", { name: "Удалить категорию «Фотографии»?" })).toBeInTheDocument();
    expect(screen.getByText(/В ранее созданных заявках категория останется/)).toBeInTheDocument();

    fireEvent.click(screen.getByRole("button", { name: /^Удалить категорию$/ }));
    await waitFor(() => expect(mocks.deleteCategory).toHaveBeenCalledWith("category-1"));
    await waitFor(() => expect(screen.queryByRole("alertdialog")).not.toBeInTheDocument());
  });

  it("allows removing a previously used category from the directory", async () => {
    // Existing task references are retained by the database migration.
    mocks.deleteCategory.mockResolvedValue(undefined);
    renderPanel();
    const row = screen.getByRole("row", { name: "Редактировать категорию Фотографии" });
    fireEvent.click(within(row).getByRole("button", { name: "Удалить категорию Фотографии" }));
    expect(screen.getByText(/В ранее созданных заявках категория останется/)).toBeInTheDocument();
    expect(screen.getByText(/Категория станет недоступна для новых заявок/)).toBeInTheDocument();
    expect(screen.getByText(/их история не изменится/)).toBeInTheDocument();
    expect(mocks.deleteCategory).not.toHaveBeenCalled();
    fireEvent.click(screen.getByRole("button", { name: /^Удалить категорию$/ }));
    await waitFor(() => expect(mocks.deleteCategory).toHaveBeenCalledWith("category-1"));
    await waitFor(() => expect(screen.queryByRole("alertdialog")).not.toBeInTheDocument());
  });

  it("keeps the confirmation open if the archive command fails", async () => {
    mocks.deleteCategory.mockRejectedValue(new Error("Операция временно недоступна"));
    renderPanel();
    const row = screen.getByRole("row", { name: "Редактировать категорию Фотографии" });
    fireEvent.click(within(row).getByRole("button", { name: "Удалить категорию Фотографии" }));
    fireEvent.click(screen.getByRole("button", { name: /^Удалить категорию$/ }));
    await waitFor(() => expect(toastError).toHaveBeenCalledWith("Операция временно недоступна"));
    expect(screen.queryByRole("alert")).not.toBeInTheDocument();
    expect(screen.getByRole("alertdialog")).toBeInTheDocument();
  });
});
