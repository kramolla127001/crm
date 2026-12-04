import { useEffect, useMemo } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { createClient } from "@supabase/supabase-js";
import { toast } from "@/lib/toast";
import { findActiveArticleConflict, isActiveArticleDuplicate, readableTaskActionError, taskErrorMessage } from "@/lib/task-errors";
import { LocalApiError, currentLocalSession } from "@/lib/local-client";
import {confirmedTaskStage} from "@/lib/task-stage-synchronization";
import { SUPABASE_URL, SUPABASE_PUBLISHABLE_KEY } from "@/lib/supabase";
import {
  fetchCategories,
  fetchProfiles,
  fetchTask,
  fetchTasks,
  hydrateTask,
  qk,
  runTaskAction,
} from "@/lib/api";

import type { Category, Profile, Task, TaskAction } from "@/lib/types";

export function useProfiles() {
  const q = useQuery({ queryKey: qk.profiles, queryFn: fetchProfiles, staleTime: 60_000 });
  const map = useMemo(() => new Map<string, Profile>((q.data ?? []).map((p) => [p.id, p])), [q.data]);
  return { ...q, list: q.data ?? [], map };
}

export function useCategories() {
  const q = useQuery({ queryKey: qk.categories, queryFn: fetchCategories, staleTime: 60_000 });
  const map = useMemo(
    () => new Map<string, Category>((q.data ?? []).map((c) => [c.id, c])),
    [q.data],
  );
  return { ...q, list: q.data ?? [], map };
}

export function useTasks() {
  const profiles = useProfiles();
  const categories = useCategories();
  const q = useQuery({ queryKey: qk.tasks, queryFn: fetchTasks, staleTime: 15_000 });
  const tasks = useMemo(
    () => (q.data ?? []).map((t) => hydrateTask(t, profiles.map, categories.map)),
    [q.data, profiles.map, categories.map],
  );
  return { ...q, tasks, profiles, categories };
}

export function useTask(id: string) {
  const profiles = useProfiles();
  const categories = useCategories();
  const q = useQuery({
    queryKey: qk.task(id),
    queryFn: () => fetchTask(id),
    // Keep the stylist-verification tag current while a reviewer has this task open.
    refetchInterval: (query) => query.state.data?.status === "review" ? 20_000 : false,
  });
  const task = useMemo(
    () => (q.data ? hydrateTask(q.data, profiles.map, categories.map) : null),
    [q.data, profiles.map, categories.map],
  );
  return { ...q, task, profiles, categories };
}

/** A broadcast is an opaque refresh signal, never task data.
 * Browsers hold only custom CRM sessions, NOT Supabase Auth identities.
 * The public channel carries an empty payload; task records are reloaded
 * through crm-gateway, which applies server-side permissions on every fetch.
 */
export const CRM_TASK_LIST_REALTIME_TOPIC = "crm-task-list-invalidated-v1";

export function useRealtimeInvalidate(
  channel: string,
  table: string,
  keys: readonly (readonly unknown[])[],
  filter?: string,
) {
  const qc = useQueryClient();
  useEffect(() => {
    const sessionToken = currentLocalSession()?.token;
    if (!sessionToken) return;

    // Retain a 20-second backup when a socket disconnects or a tab wakes up.
    const refresh = () => {
      if (document.visibilityState !== "visible" ||
          currentLocalSession()?.token !== sessionToken) return;
      keys.forEach((key) => { void qc.invalidateQueries({ queryKey: key }); });
      // The task modal is a mounted child of the list. Update its status,
      // stage timeline and other active task queries in the same refresh.
      void qc.invalidateQueries({ queryKey: ["task"] });
    };

    // Coalesce and throttle bursts of anonymous invalidation signals
    // to avoid repeated full-list API requests.
    let queued: number | undefined;
    let lastRefresh = 0;
    const scheduleRefresh = () => {
      if (queued !== undefined) return;
      const delay = Math.max(0, 750 - (Date.now() - lastRefresh));
      queued = window.setTimeout(() => {
        queued = undefined;
        lastRefresh = Date.now();
        refresh();
      }, delay);
    };

    const fallback = window.setInterval(refresh, 20_000);
    let connected = false;
    // When WebSocket is unavailable, poll more often so cross-user status
    // changes remain visible within a few seconds rather than 20 seconds.
    const disconnectedFallback = window.setInterval(() => {
      if (!connected && navigator.onLine !== false) refresh();
    }, 4_000);
    const onResume = () => { scheduleRefresh(); };
    document.addEventListener("visibilitychange", onResume);
    window.addEventListener("online", onResume);

    // Realtime-only Supabase client. It never signs in an employee, does not
    // persist browser auth tokens, and cannot query task tables directly.
    const realtime = createClient(SUPABASE_URL, SUPABASE_PUBLISHABLE_KEY, {
      auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false },
    });
    const subscription = realtime
      .channel(CRM_TASK_LIST_REALTIME_TOPIC, { config: { private: false } })
      .on("broadcast", { event: "invalidate" }, scheduleRefresh)
      .subscribe((status) => {
        // Catch changes made during initial connection and reconnection.
        if (status === "SUBSCRIBED") {
          connected = true;
          scheduleRefresh();
        } else if (status === "CHANNEL_ERROR" || status === "TIMED_OUT" || status === "CLOSED") {
          connected = false;
        }
      });

    return () => {
      window.clearInterval(fallback);
      window.clearInterval(disconnectedFallback);
      if (queued !== undefined) window.clearTimeout(queued);
      document.removeEventListener("visibilitychange", onResume);
      window.removeEventListener("online", onResume);
      void realtime.removeChannel(subscription);
    };
    // Only one subscription per mounted tasks view. The keys are stable in
    // purpose and intentionally not a dependency (callers pass inline arrays).
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [channel, table, filter, qc]);
}

export function useInvalidateTask(taskId: string) {
  const qc = useQueryClient();
  return () => {
    qc.invalidateQueries({ queryKey: qk.task(taskId) });
    qc.invalidateQueries({ queryKey: qk.taskPart(taskId,"activity") });
    qc.invalidateQueries({ queryKey: qk.taskPart(taskId,"stylist_conclusions") });
    qc.invalidateQueries({ queryKey: qk.tasks });
    // Finished phase runs appear in the employee Done and overview columns.
    qc.invalidateQueries({ queryKey: ["phase_archives"] });
  };
}

export function useTaskAction(taskId: string, taskNumber?: number) {
  const invalidate = useInvalidateTask(taskId);
  const qc=useQueryClient();
  return useMutation({
    mutationFn: async (args: { action: TaskAction; payload?: Record<string, unknown>; success?: string }) => {
      try {
        return await runTaskAction(taskId, args.action, args.payload ?? {});
      } catch (error) {
        // On article edits, identify the other request through authorized reads.
        // The server's 409 response intentionally does not expose row identities.
        if (args.action === "update" && isActiveArticleDuplicate(error) &&
            typeof args.payload?.['ld_article'] === "string") {
          let conflictingNumber: number | null = null;
          try {
            const [currentTask, visibleTasks] = await Promise.all([fetchTask(taskId), fetchTasks()]);
            if (currentTask) {
              const match = findActiveArticleConflict(
                visibleTasks.filter(task => task.id !== taskId),
                currentTask.category_id,
                args.payload['ld_article'],
              );
              if (match && Number.isSafeInteger(match.number) && match.number > 0)
                conflictingNumber = match.number;
            }
          } catch {
            // If lookup fails or the other task is inaccessible, retain the original error.
          }
          if (conflictingNumber !== null) {
            throw new LocalApiError(
              `Этот артикул уже используется в активной заявке №${conflictingNumber} этой категории`,
              409, "TASK_ACTIVE_ARTICLE_DUPLICATE",
            );
          }
        }
        throw readableTaskActionError(error);
      }
    },
    onSuccess: (data, args) => {
      // The server returns the committed task row. Update its workflow
      // identity before the task and activity queries refetch independently,
      // otherwise an older history response can reopen the previous stage.
      if(data?.task)qc.setQueryData<Task|null>(qk.task(taskId),cached=>
        confirmedTaskStage(cached,data.task,taskId));
      toast.success(taskErrorMessage(taskNumber, args.success ?? "Готово"));
      invalidate();
    },
    onError: (e: Error) => {
      toast.error(taskErrorMessage(taskNumber,e.message));
      invalidate();
    },
  });
}
