/** Shared frontend limits. The server also enforces both at the DB/storage layer. */
export const MAX_PHOTOS_PER_KIND = 15; // Stage comment photo attachments (separate cap).
export const MAX_GALLERY_PHOTOS_PER_KIND = 20; // Galleries inside an existing task modal.
export const MAX_CREATION_PHOTOS = 20; // Manager references in the create-task dialog.
export const MAX_PHOTO_BYTES = 15 * 1024 * 1024;
export const PHOTO_MIME_TYPES = ["image/jpeg","image/png","image/webp","image/gif"] as const;

export function selectPhotoUploadBatch(
 incoming:readonly File[], existingCount:number, pendingCount=0, maxPhotos=MAX_PHOTOS_PER_KIND,
): { accepted: File[]; invalidCount:number; excessCount:number } {
 const valid=incoming.filter(f=>
  PHOTO_MIME_TYPES.includes(f.type as typeof PHOTO_MIME_TYPES[number]) &&
  f.size>0 && f.size<=MAX_PHOTO_BYTES);
 const available=Math.max(0,maxPhotos-Math.max(0,existingCount)-Math.max(0,pendingCount));
 return {
  accepted:valid.slice(0,available),
  invalidCount:incoming.length-valid.length,
  excessCount:Math.max(0,valid.length-available),
 };
}

/** A finished or failed upload must not leave a ghost preview tile. */
export function isUploadInFlight(stage:string):boolean {
 return stage!=="done"&&stage!=="error";
}

/** A registered upload keeps its local thumbnail until its saved slot is visible.
 * Once the server card exists, the same blob preview is handed to that card.
 */
export function shouldShowUploadPreview(stage:string,hasSavedPhoto:boolean):boolean {
  return isUploadInFlight(stage) || (stage==="done" && !hasSavedPhoto);
}
