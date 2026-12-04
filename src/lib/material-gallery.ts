import type { AssetKind, AssetSlot, ReviewState, TaskAction, TaskStatus } from "./types";

/** Review badges are only meaningful for the material currently being approved. */
export function shouldShowPhotoReviewStatus(kind: AssetKind, status: TaskStatus): boolean {
  return (kind === "ai" && status === "review") ||
    (kind === "design" && status === "design_review");
}

/**
 * Re-select an already uploaded version ONLY while actively revising
 * creator/design work. The authenticated server atomically changes the
 * current version pointer and restores pending review without file copying.
 * Approved or purged photos are never selectable.
 */
export function canChoosePhotoVersion(
 kind:AssetKind, status:TaskStatus, reviewState:ReviewState,
):boolean {
 const onRework=(kind==="ai"&&status==="rework") ||
  (kind==="design"&&status==="design_rework");
 return onRework && (reviewState==="pending" || reviewState==="rejected");
}

/**
 * The image group relevant to each workflow stage. Read-only review stages
 * show their corresponding material, while "ready" and closed stages have
 * no currently active group.
 *
 * Presentation only: uploadableKinds and SQL still enforce permissions.
 */
/** Hide manager source references from ready and closed-stage accordions. */
export function hideManagerReferencesInStage(status: TaskStatus, kind: AssetKind): boolean {
  return kind === "manager_reference" &&
    (status === "ready" || status === "completed" || status === "cancelled");
}

export function activeMaterialKind(status: TaskStatus): AssetKind | null {
  switch (status) {
    case "to_do":
      return "manager_reference";
    case "stylist":
      return "stylist_reference";
    case "in_progress":
    case "rework":
    case "review":
      return "ai";
    case "testing":
      return "test_screenshot";
    case "design":
    case "design_review":
    case "design_rework":
      return "design";
    case "ready":
    case "completed":
    case "cancelled":
      return null;
  }
}

export function materialGalleryPresentation(
  status: TaskStatus,
  kind: AssetKind,
  hasImages: boolean,
  hasPendingUploads = false,
): { visible: boolean; defaultExpanded: boolean } {
  if (hideManagerReferencesInStage(status,kind) ||
      (kind === "manager_reference" && !hasImages && !hasPendingUploads)) {
    return {visible:false,defaultExpanded:false};
  }
  const current = activeMaterialKind(status) === kind;
  // Preserve access to past pictures, including after manually overriding a status.
  return {
    visible: current || hasImages || hasPendingUploads,
    // Only the gallery that belongs to this workflow stage opens by default.
    // Other photos (including pending uploads) remain accessible collapsed.
    defaultExpanded: current,
  };
}

/** Choose the last gallery that is actually rendered in an active stage.
 * Hidden galleries or galleries without permission must not affect the choice;
 * previous workflow stages always start with every gallery folded.
 */
export function lastAvailableMaterialGallery(
 visibleKinds:readonly AssetKind[],
 isCurrentVisit:boolean,
):AssetKind|null {
 return isCurrentVisit?(visibleKinds.at(-1)??null):null;
}

/**
 * A status-oriented fallback used by independent gallery presentations.
 * The modal uses lastAvailableMaterialGallery AFTER visibility/RBAC filtering.
 */
export function defaultExpandedMaterialGallery(
 status:TaskStatus,kind:AssetKind,isCurrentVisit:boolean,
 hasImages:boolean,hasPendingUploads=false,
):boolean {
 if(!isCurrentVisit)return false;
 const presentation=materialGalleryPresentation(status,kind,hasImages,hasPendingUploads);
 return presentation.visible && presentation.defaultExpanded;
}

/**
 * Whether a gallery needs a visible section on a particular workflow visit.
 * Historical/read-only visits show only saved photos. On the current visit,
 * an empty upload area is retained only when uploads or workflow actions are
 * available; optional manager references still stay hidden until populated.
 */
export function shouldShowStageMaterialGallery(
  status: TaskStatus,
  kind: AssetKind,
  hasImages: boolean,
  hasPendingUploads: boolean,
  isCurrentStage: boolean,
  canUpload: boolean,
  hasStageAction = false,
  isPreparationQueue = false,
): boolean {
  if (hideManagerReferencesInStage(status, kind)) return false;
  // A queued visit is read-only. Never display its own empty producer gallery,
  // including when a broad role grant still exposes a handoff action.
  if (isCurrentStage && isPreparationQueue)
    return kind === "manager_reference" && hasImages;
  if (hasImages || (isCurrentStage && hasPendingUploads)) return true;
  // At initial intake, managers with upload rights may add the first photo.
  // In all later stages, an empty manager gallery is hidden.
  if (kind === "manager_reference")
    return isCurrentStage && status === "to_do" && canUpload;
  return isCurrentStage && (canUpload || hasStageAction);
}

/**
 * The initial manager-reference gallery stays open on its own stage, but in
 * later stages it must be collapsible even when it is the only photo group.
 * This keeps non-stage material collapsed without hiding it from users.
 */
export function canCollapseMaterialGallery(
  kind: AssetKind,
  visibleGalleryCount: number,
  stageStatus?: TaskStatus,
): boolean {
  return kind !== "manager_reference" || visibleGalleryCount > 1 ||
    (stageStatus !== undefined && activeMaterialKind(stageStatus) !== kind);
}


/** An AI/design submission needs a committed photo. On rework, all rejected
 * photos must be corrected before the submit button becomes active.
 * This mirrors the existing client submission validation; server checks remain.
 */
export function hasSubmittableGalleryPhotos(
 kind:"ai"|"design",
 status:TaskStatus,
 slots:readonly Pick<AssetSlot,"kind"|"current_version_id"|"review_state">[]|null|undefined,
):boolean {
 if(!slots)return false;
 const photos=slots.filter(slot=>slot.kind===kind);
 if(!photos.some(slot=>!!slot.current_version_id))return false;
 if((kind==="ai"&&status==="rework") || (kind==="design"&&status==="design_rework"))
  return !photos.some(slot=>slot.review_state==="rejected" ||
   (kind==="design"&&!slot.current_version_id));
 return true;
}

/** A handoff button belongs to the active producer's own gallery only.
 * This is a UI hint: PostgreSQL validates the actor and transition again.
 */
export type GalleryHandoffAction="finish_stylist"|"submit_ai"|"submit_design"|"finish_test";
export function galleryHandoffAction(
 status:TaskStatus,kind:AssetKind,isCurrentStage:boolean,allowed:readonly TaskAction[],
 workflowStageId?:string,
):GalleryHandoffAction|null{
 if(!isCurrentStage)return null;
 if(status==="stylist" && workflowStageId!=="styling.active")return null;
 const action:GalleryHandoffAction|null=
  status==="stylist"&&kind==="stylist_reference"?"finish_stylist":
  status==="in_progress"&&kind==="ai"?"submit_ai":
  status==="design"&&kind==="design"?"submit_design":
  status==="testing"&&kind==="test_screenshot"?"finish_test":null;
 return action&&allowed.includes(action)?action:null;
}
