import type {AssetSlot} from "./types";

/** Count only current, committed and non-purged stylist references.
 * Deleted slots are already excluded by the authorized slots API.
 * PostgreSQL independently enforces this at the status transition.
 */
export function hasCompletedStylistPhoto(
 slots:readonly Pick<AssetSlot,"kind"|"current_version_id"|"current">[]|null|undefined,
):boolean {
 return !!slots?.some(slot=>slot.kind==="stylist_reference" &&
  !!slot.current_version_id && !!slot.current && !slot.current.file_purged_at);
}
export const STYLIST_PHOTO_REQUIRED_MESSAGE=
 "Перед передачей креатору загрузите хотя бы одно изображение стилиста";
