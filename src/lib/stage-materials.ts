import { activeMaterialKind, hideManagerReferencesInStage } from "@/lib/material-gallery";
import type { ActivityStage } from "@/lib/task-activity";
import type { AssetKind, AssetSlot, AssetVersion, TaskStatus } from "@/lib/types";

/**
 * A stage accordion represents ONE workflow visit, not a cumulative gallery.
 * Only uploads from that visit are shown, except task-wide manager references\n * and stylist references visible in creator work and AI review/rework.\n * Review statuses represent a snapshot of the FULL submitted set as of
 * that review visit, including photos approved in earlier cycles that were
 * not replaced during the latest rework. Rework itself still shows only the
 * photos submitted in its immediately preceding production visit.
 *
 * All version records remain in the authorized slots API, and the History
 * timeline still uses the full activity list. This filters presentation only.
 */
const submissionStatuses: Partial<Record<TaskStatus, readonly TaskStatus[]>> = {
 review: ["in_progress", "rework"],
 rework: ["in_progress", "rework"],
 design_review: ["design", "design_rework"],
 design_rework: ["design", "design_rework"],
};

export function stageMaterialSlots(
 stages: readonly ActivityStage[],
 stage: ActivityStage,
 slots: readonly AssetSlot[],
 kind: AssetKind,
): AssetSlot[] {
 // Exclude manager source references from these three status sections only;
 // uploaded files and historical audit events remain unchanged.
 if(hideManagerReferencesInStage(stage.status,kind))return [];
 const visit=stages.findIndex(candidate=>candidate.id===stage.id);
 if(visit<0)return [];
 const start=Date.parse(stage.started_at);
 const end=visit===0?Number.POSITIVE_INFINITY:Date.parse(stages[visit-1]!.started_at);
 if(!Number.isFinite(start)||Number.isNaN(end))return [];

 // A completed review is the entire snapshot at its transition out:
 // retain earlier approved, unchanged photos alongside newly revised ones.
 // The upper bound still prevents future uploads appearing in older reviews.
 const reviewing=(stage.status==="review"&&kind==="ai") ||
  (stage.status==="design_review"&&kind==="design");
 // In production, keep the current visit's tile and photo boundaries.
 // In rework, expose *earlier versions of that same slot* in its version
 // picker, so an authorized creator/designer can reselect one without upload.
 let startOfContent=start;
 const producers=reviewing?undefined:submissionStatuses[stage.status];
 if(producers && activeMaterialKind(stage.status)===kind) {
  const previousProduction=stages.slice(visit+1).find(older=>
   producers.includes(older.status));
  if(previousProduction)startOfContent=Date.parse(previousProduction.started_at);
 }
 if(!Number.isFinite(startOfContent))return [];

 return slots.flatMap(slot=>{
  if(slot.kind!==kind)return [];
  // Removed/unregistered materials may remain in the audit history, but must
  // not appear again in the active contents of a status accordion.
  if(!slot.current)return [];

  const candidates=slot.versions.filter(version=>{
   const uploadedAt=Date.parse(version.created_at);
   // Manager references remain task-wide. Stylist references are also
   // available read-only during creator work and AI review/rework, even
   // though they were uploaded on the preceding stylist visit. The upper bound keeps future uploads
   // out of historical work visits.
   const carryReferences=kind==="manager_reference" ||
    (kind==="stylist_reference"&&
     (stage.status==="in_progress" || stage.status==="review" || stage.status==="rework"));
   const lowerBound=carryReferences||reviewing
    ?Number.NEGATIVE_INFINITY:startOfContent;
   return Number.isFinite(uploadedAt) &&
    uploadedAt>=lowerBound && uploadedAt<end;
  });
  const latestUploaded=candidates.reduce<AssetVersion|null>((latest,version)=>
   !latest || version.version_number>latest.version_number?version:latest,null);
  if(!latestUploaded)return [];
  const revising=(stage.status==="rework"&&kind==="ai") ||
    (stage.status==="design_rework"&&kind==="design");
  // In the active rework visit, an older already-uploaded version may be
  // intentionally reselected. Respect the persisted current_version_id,
  // rather than always reverting the thumbnail to the highest version number.
  const selected=visit===0&&revising
   ?candidates.find(version=>version.id===slot.current_version_id)
   :undefined;
  const mostRecent=selected??latestUploaded;
  // One tile per slot, all previously captured revisions in its menu.
  // Historical reviews cannot see versions added after that visit.
  const versionHistory=reviewing||revising;
  const versions=versionHistory
   ?slot.versions.filter(version=>{
     const uploadedAt=Date.parse(version.created_at);
     return Number.isFinite(uploadedAt) && uploadedAt<end &&
      (visit===0&&revising || version.version_number<=mostRecent.version_number);
    }).sort((a,b)=>b.version_number-a.version_number)
   :[mostRecent];
  return [{
   ...slot,
   current:mostRecent,
   current_version_id:mostRecent.id,
   versions,
  }];
 });
}
