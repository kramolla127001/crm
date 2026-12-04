export { LocalApiError } from "../local-client";

export const qk = {
  profile: (id: string) => ["profile", id] as const,
  profiles: ["profiles"] as const,
  categories: ["categories"] as const,
  tasks: ["tasks"] as const,
  task: (id: string) => ["task", id] as const,
  taskPart: (id: string, part: string) => ["task", id, part] as const,
  analytics: (month: string) => ["analytics", month] as const,
};
export async function errorMessage(err: unknown): Promise<string> {
  if (err instanceof Error) return err.message;
  return "Неизвестная ошибка";
}
export class AppError extends Error {}
