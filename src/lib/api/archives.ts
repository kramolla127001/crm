import { gateway } from "../local-client";

export interface PhaseArchiveSummary {
 run_id:string;
 task_id:string;
 phase:"styling"|"creator"|"design"|"testing";
 iteration:number;
 assignee_id:string|null;
 captured_at:string;
 number:number;
 ld_article:string|null;
 priority:string;
 category_id:string;
}

export interface PhaseArchiveDetail {
 run_id:string;
 task_id:string;
 captured_at:string;
 event_cutoff_id:number|null;
 phase:PhaseArchiveSummary["phase"];
 iteration:number;
 assignee_id:string|null;
 completed_at:string;
 task_snapshot:Record<string,unknown>;
 file_versions:Array<Record<string,unknown>>;
 event_snapshot:{
  events:Array<Record<string,unknown>>;
  comments:Array<Record<string,unknown>>;
  stage_comments:Array<Record<string,unknown>>;
 };
}

/** Immutable phase archives do not inherit the live task's later history. */
export const fetchPhaseArchives = () =>
 gateway<PhaseArchiveSummary[]>("phase_archives");
export const fetchPhaseArchive = (runId:string) =>
 gateway<PhaseArchiveDetail|null>("phase_archive",{run_id:runId});
