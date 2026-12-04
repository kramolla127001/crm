import { gateway } from "../local-client";
import type { Category } from "../types";
import { AppError } from "./shared";

export async function fetchCategories(): Promise<Category[]> {
  return gateway<Category[]>("categories");
}

export async function saveCategory(cat: Partial<Category> & { id?: string }) {
  await gateway("category_save", cat as Record<string, unknown>);
}
export async function deleteCategory(id: string): Promise<void> {
  const result = await gateway<{ ok: boolean }>("category_delete", { id });
  if (!result?.ok) throw new AppError("Не удалось подтвердить удаление категории");
}
