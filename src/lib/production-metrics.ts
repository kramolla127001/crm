import type { Task } from "./types";
import { isClosed } from "./format";

const day = 86_400_000;
type MetricTask = Pick<Task, "status" | "created_at" | "completed_at" | "deadline_at">;

export function monthBounds(month: string, offset = 0) {
  const year = Number(month.slice(0, 4));
  const number = Number(month.slice(5, 7));
  const start = Date.UTC(year, number - 1 + offset, 1);
  const end = Date.UTC(year, number + offset, 1);
  return { start, end };
}

export function inPeriod(value: string | null, start: number, end: number) {
  const time = value ? Date.parse(value) : NaN;
  return time >= start && time < end;
}

export function summarizeMonth(tasks: readonly MetricTask[], start: number, end: number) {
  let created = 0, finished = 0, scheduled = 0, onTime = 0;
  const durations: number[] = [];
  for (const task of tasks) {
    if (inPeriod(task.created_at, start, end)) created++;
    if (task.status !== "completed" || !task.completed_at || !inPeriod(task.completed_at, start, end)) continue;
    finished++;
    const completed = Date.parse(task.completed_at);
    const duration = completed - Date.parse(task.created_at);
    if (duration >= 0) durations.push(duration / day);
    const deadline = Date.parse(task.deadline_at ?? "");
    if (Number.isFinite(deadline)) {
      scheduled++;
      if (completed <= deadline) onTime++;
    }
  }
  durations.sort((a,b) => a-b);
  const mid = Math.floor(durations.length / 2);
  const medianDays = durations.length ? (durations[mid]! + durations[Math.floor((durations.length-1)/2)]!) / 2 : null;
  return {created, finished, scheduled, onTime, medianDays};
}

export function currentQueue(tasks: readonly MetricTask[], now: number) {
  const open = tasks.filter(task => !isClosed(task));
  return {total: open.length, overdue: open.filter(task => Date.parse(task.deadline_at ?? "") < now).length};
}
