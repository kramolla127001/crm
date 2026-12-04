import type {QueryClient} from "@tanstack/react-query";
import {qk,type PhaseArchiveDetail,type PhaseArchiveSummary} from "./api";
import type {Task} from "./types";

/** Update every currently cached Kanban projection immediately after a
 * CONFIRMED permanent task deletion. Archives are queried per-user, so
 * invalidating just qk.tasks leaves orphaned "Готово" cards on screen.
 * Never run before the server confirms deletion or on a failed deletion.
 */
export async function evictDeletedTaskFromKanban(
 query:QueryClient,taskId:string,
):Promise<void> {
 // In-flight reads must not put the deleted task/snapshots back into cache.
 await Promise.all([
  query.cancelQueries({queryKey:qk.tasks}),
  query.cancelQueries({queryKey:["phase_archives"]}),
 ]);
 const removedRuns=new Set<string>();
 for(const [,list] of query.getQueriesData<PhaseArchiveSummary[]>({
  queryKey:["phase_archives"],
 })) {
  for(const archive of list??[])
   if(archive.task_id===taskId)removedRuns.add(archive.run_id);
 }
 query.setQueryData<Task[]>(qk.tasks,rows=>rows?.filter(row=>row.id!==taskId));
 // Prefix updates all cached role/user variants, including inactive queries.
 query.setQueriesData<PhaseArchiveSummary[]>({queryKey:["phase_archives"]},
  rows=>rows?.filter(row=>row.task_id!==taskId));
 // The task and its subqueries (photos, comments, activity, etc.) are gone.
 query.removeQueries({queryKey:qk.task(taskId)});
 // Avoid accidentally reopening a deleted snapshot from its cached details.
 query.removeQueries({predicate:entry=>
  entry.queryKey[0]==="phase_archive" &&
  (removedRuns.has(String(entry.queryKey[entry.queryKey.length-1])) ||
   (entry.state.data as PhaseArchiveDetail|null|undefined)?.task_id===taskId),
 });
 // Refetch from the authorization-aware backend to reconcile a concurrent
 // write; the local removal above already updated the UI without waiting.
 void Promise.all([
  query.invalidateQueries({queryKey:qk.tasks}),
  query.invalidateQueries({queryKey:["phase_archives"]}),
  query.invalidateQueries({queryKey:["analytics"]}),
 ]);
}
