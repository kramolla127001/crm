import { gateway } from "../local-client";
import type { TaskEvent, TaskActivityRecord, StylistConclusion, ReviewRejection, TestResult, DesignSubmission } from "../types";

/**
 * PostgreSQL task_events.id is BIGINT and JSON encodes it as a number.
 * The UI uses string IDs in timelines, stage visit keys and comparisons.
 * Normalize at the API boundary rather than trusting TypeScript's cast.
 */
type WireEventId<T extends { id: string }> = Omit<T,"id"> & { id: string | number };
export function normalizeTaskActivityIds(rows: readonly WireEventId<TaskActivityRecord>[]): TaskActivityRecord[] {
 return rows.map(row=>({...row,id:String(row.id)}));
}
export const fetchEvents = async (taskId: string): Promise<TaskEvent[]> => {
 const rows=await gateway<WireEventId<TaskEvent>[]>("events",{task_id:taskId});
 return rows.map(row=>({...row,id:String(row.id)}));
};
export const fetchTaskActivity = async (taskId:string): Promise<TaskActivityRecord[]> => {
 const rows=await gateway<WireEventId<TaskActivityRecord>[]>("task_activity",{task_id:taskId});
 return normalizeTaskActivityIds(rows);
};
/** Independent, permission-checked audit reads. The basic activity is a stage-only feed. */
export const fetchTaskHistory = async(taskId:string):Promise<TaskActivityRecord[]> =>
 normalizeTaskActivityIds(await gateway<WireEventId<TaskActivityRecord>[]>("task_history",{task_id:taskId}));
export const fetchTaskLogs = async(taskId:string):Promise<TaskActivityRecord[]> =>
 normalizeTaskActivityIds(await gateway<WireEventId<TaskActivityRecord>[]>("task_logs",{task_id:taskId}));
export const fetchStylistConclusions = (taskId: string) =>
 gateway<StylistConclusion[]>("stylist_conclusions", { task_id: taskId });
export const fetchRejections = (taskId: string) => gateway<ReviewRejection[]>("rejections", { task_id: taskId });
export const fetchTestResults = (taskId: string) => gateway<TestResult[]>("test_results", { task_id: taskId });
export const fetchDesignSubmissions = (taskId: string) => gateway<DesignSubmission[]>("design_submissions", { task_id: taskId });
