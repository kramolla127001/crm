import { describe, expect, it } from "vitest";
import { LocalApiError } from "@/lib/local-client";
import {
  findActiveArticleConflict, isActiveArticleDuplicate, isDuplicateReworkRejection,
  readableTaskActionError, REWORK_DUPLICATE_EXPLANATION, taskErrorMessage,
} from "@/lib/task-errors";

describe("active article duplicate error", () => {
  it("recognizes a stable backend conflict code", () => {
    expect(isActiveArticleDuplicate(new LocalApiError("Заявка уже существует", 409, "TASK_ACTIVE_ARTICLE_DUPLICATE"))).toBe(true);
  });

  it("recognizes the legacy PostgreSQL uniqueness error without exposing it in the UI", () => {
    const error = new LocalApiError('duplicate key value violates unique constraint "tasks_active_article_category"', 409, "23505");
    expect(isActiveArticleDuplicate(error)).toBe(true);
  });

  it("does not disguise unrelated database or authorization errors", () => {
    expect(isActiveArticleDuplicate(new LocalApiError('duplicate key value violates unique constraint "roles_name_unique"', 409, "23505"))).toBe(false);
    expect(isActiveArticleDuplicate(new LocalApiError("Недостаточно прав", 403, "42501"))).toBe(false);
    expect(isActiveArticleDuplicate(new Error("Network error"))).toBe(false);
  });
});


describe("conflicting active task number", () => {
 const tasks = [
  {id:"task-41",number:41,category_id:"cat-a",ld_article:"  AB-123  ",status:"review"},
  {id:"task-42",number:42,category_id:"cat-b",ld_article:"AB-123",status:"in_progress"},
  {id:"task-43",number:43,category_id:"cat-a",ld_article:"closed",status:"completed"},
  {id:"task-44",number:44,category_id:"cat-a",ld_article:"cancelled",status:"cancelled"},
 ];
 it("finds the existing visible task number with normalized article and category", () => {
  expect(findActiveArticleConflict(tasks,"cat-a","ab-123")?.number).toBe(41);
  expect(findActiveArticleConflict(tasks,"cat-b"," AB-123 ")?.number).toBe(42);
 });
 it("never supplies the number for a different category, a closed task or an inaccessible task", () => {
  expect(findActiveArticleConflict(tasks,"cat-a","closed")).toBeNull();
  expect(findActiveArticleConflict(tasks,"cat-a","cancelled")).toBeNull();
  expect(findActiveArticleConflict(tasks,"cat-c","AB-123")).toBeNull();
  expect(findActiveArticleConflict([],"cat-a","AB-123")).toBeNull();
 });
 it("does not fabricate a number for blank input", () => {
  expect(findActiveArticleConflict(tasks,"cat-a","  ")).toBeNull();
  expect(findActiveArticleConflict(tasks,"","AB-123")).toBeNull();
 });
});

describe("task-scoped notification formatting", () => {
 it("adds a number to success and error messages", () => {
  expect(taskErrorMessage(57,"Изменения сохранены")).toBe("Заявка №57: Изменения сохранены");
  expect(taskErrorMessage(57,"Не удалось сохранить")).toBe("Заявка №57: Не удалось сохранить");
 });
 it("does not double-prefix or invent a number when absent", () => {
  expect(taskErrorMessage(57,"Заявка №57: Изменения сохранены")).toBe("Заявка №57: Изменения сохранены");
  expect(taskErrorMessage(undefined,"Неверный артикул")).toBe("Неверный артикул");
 });
});

describe("friendly repeat-rework notification",()=>{
 it("converts the reported PostgreSQL constraint error into a next-step explanation",()=>{
  const raw=new LocalApiError(
   'duplicate key value violates unique constraint "review_rejections_slot_id_cycle_stage_key"',
   409,"23505");
  expect(isDuplicateReworkRejection(raw)).toBe(true);
  const friendly=readableTaskActionError(raw);
  expect(friendly).toBeInstanceOf(LocalApiError);
  expect((friendly as LocalApiError).code).toBe("REWORK_REJECTION_ALREADY_RECORDED");
  expect(friendly.message).toBe(REWORK_DUPLICATE_EXPLANATION);
  expect(taskErrorMessage(65,friendly.message)).toContain("Заявка №65:");
  expect(friendly.message).toContain("новую проверку");
  expect(friendly.message).not.toContain("unique constraint");
 });
 it("recognizes a normalized backend response for AI or design review",()=>{
  const message=new LocalApiError(REWORK_DUPLICATE_EXPLANATION,409,
   "REWORK_REJECTION_ALREADY_RECORDED");
  expect(isDuplicateReworkRejection(message)).toBe(true);
  expect(readableTaskActionError(message).message).toBe(REWORK_DUPLICATE_EXPLANATION);
 });
 it("never changes other uniqueness, permission or transport errors",()=>{
  const unrelated=new LocalApiError(
   'duplicate key value violates unique constraint "tasks_active_article_category"',409,"23505");
  const forbidden=new LocalApiError("Недостаточно прав",403,"42501");
  const otherStatus=new LocalApiError(
   'duplicate key value violates unique constraint "review_rejections_slot_id_cycle_stage_key"',400,"23505");
  for(const error of [unrelated,forbidden,otherStatus,new Error("Network error")]){
   expect(isDuplicateReworkRejection(error)).toBe(false);
   expect(readableTaskActionError(error)).toBe(error);
  }
 });
});
