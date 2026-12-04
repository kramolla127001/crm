import { useQuery } from "@tanstack/react-query";
import {
  fetchComments,
  fetchStageComments,
  fetchDesignSubmissions,
  fetchEvents,
  fetchTaskActivity,
  fetchTaskHistory,
  fetchTaskLogs,
  fetchRejections,
  fetchSlots,
  fetchStylistConclusions,
  fetchTestResults,
  qk,
} from "@/lib/api";

export const useSlots = (id: string) =>
  useQuery({ queryKey: qk.taskPart(id, "slots"), queryFn: () => fetchSlots(id) });
export const useEvents = (id: string, enabled = true) =>
  useQuery({ queryKey: qk.taskPart(id, "events"), queryFn: () => fetchEvents(id), enabled });
export const useTaskActivity = (id:string,enabled=true) =>
  useQuery({queryKey:qk.taskPart(id,"activity"),queryFn:()=>fetchTaskActivity(id),enabled});
/** Activity prefix invalidation also refreshes both protected views after mutations. */
export const useTaskHistory = (id:string,enabled=false) =>
  useQuery({queryKey:[...qk.taskPart(id,"activity"),"history"],queryFn:()=>fetchTaskHistory(id),enabled});
export const useTaskLogs = (id:string,enabled=false) =>
  useQuery({queryKey:[...qk.taskPart(id,"activity"),"logs"],queryFn:()=>fetchTaskLogs(id),enabled});
export const useStylistConclusions = (id: string, enabled = true) =>
  useQuery({ queryKey: qk.taskPart(id, "stylist_conclusions"), queryFn: () => fetchStylistConclusions(id), enabled });
export const useRejections = (id: string) =>
  useQuery({ queryKey: qk.taskPart(id, "rejections"), queryFn: () => fetchRejections(id) });
export const useTestResults = (id: string) =>
  useQuery({ queryKey: qk.taskPart(id, "test_results"), queryFn: () => fetchTestResults(id) });
export const useDesignSubmissions = (id: string, enabled = true) =>
  useQuery({ queryKey: qk.taskPart(id, "design"), queryFn: () => fetchDesignSubmissions(id), enabled });
export const useStageComments = (id: string, enabled = true) =>
  useQuery({queryKey:qk.taskPart(id,"stage_comments"),queryFn:()=>fetchStageComments(id),enabled});
export const useComments = (id: string, enabled = true) =>
  useQuery({ queryKey: qk.taskPart(id, "comments"), queryFn: () => fetchComments(id), enabled });
