import { Maximize2 } from "lucide-react";
import { fmtDateTime } from "@/lib/format";
import { ASSET_KIND_LABELS } from "@/lib/labels";
import type { ActivityEntry } from "@/lib/task-activity";
import type { AssetKind,AssetSlot,AssetVersion } from "@/lib/types";
import { SignedAssetImage } from "@/components/tasks/signed-asset-image";

export type HistoricalPhoto = {kind:AssetKind;version:AssetVersion};

/**
 * Match each upload to its own audit event. Times alone are not sufficient:
 * several photos may be uploaded in the same second and the same slot can
 * have replacement versions in different workflow stages.
 *
 * Only use versions already returned by the permission-filtered slots API.
 */
export function versionForHistoryEvent(
 item:ActivityEntry, slots:readonly AssetSlot[],
):HistoricalPhoto|null {
 if(item.source!=="event"||item.action!=="asset_version")return null;
 const id=item.details?.["slot_id"];
 const number=item.details?.["version"];
 if(typeof id!=="string"||typeof number!=="number"||!Number.isInteger(number))return null;
 const slot=slots.find(slot=>slot.id===id);
 const version=slot?.versions.find(version=>version.version_number===number);
 return slot&&version?{kind:slot.kind,version}:null;
}

/** Only the appearance of an actual stylist stage establishes that it took place. */
export function hasStylistStage(stages:readonly import("@/lib/task-activity").ActivityStage[]):boolean {
 return stages.some(stage=>stage.status==="stylist");
}

function PhotoHistoryThumbnail({version,onOpen}:{
 version:AssetVersion;onOpen:(version:AssetVersion)=>void;
}) {
 return <div className="block w-full min-w-0 overflow-hidden rounded-lg border bg-card text-left">
  <div className="relative flex aspect-[16/10] w-full items-center justify-center overflow-hidden bg-muted/30">
   {version.file_purged_at
    ? <span role="note" className="px-2 text-center text-xs text-muted-foreground">
       Файл удалён по сроку хранения
      </span>
    : <SignedAssetImage path={version.storage_path} alt={version.filename}
       className="h-full w-full object-contain"/>}
   {!version.file_purged_at&&<button type="button" onClick={()=>onOpen(version)}
    title={`Открыть ${version.filename} · ${fmtDateTime(version.created_at)}`}
    aria-label={`Просмотреть историческое фото ${version.filename}`}
    className="absolute right-1.5 top-1.5 rounded-md border border-media-foreground/20 bg-media-overlay p-1.5 text-media-foreground hover:bg-media-overlay-hover focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-primary">
    <Maximize2 className="size-3.5" aria-hidden="true"/>
   </button>}
  </div>
  <div className="space-y-1 px-2 py-1.5 text-xs">
   <div className="truncate font-medium" title={version.filename}>{version.filename}</div>
   <div className="truncate text-muted-foreground">v{version.version_number} · {fmtDateTime(version.created_at)}</div>
  </div>
 </div>;
}

/** An uploaded version appears inside its own timeline event, not in a stage footer. */
export function EventHistoricalMedia({item,onOpen}:{
 item:HistoricalPhoto;
 onOpen:(version:AssetVersion)=>void;
}) {
 return <div className="w-full max-w-40 shrink-0 space-y-1.5" aria-label="Фотография из события загрузки">
  <PhotoHistoryThumbnail version={item.version} onOpen={onOpen}/>
  <span className="block truncate text-xs text-muted-foreground">{ASSET_KIND_LABELS[item.kind]}</span>
 </div>;
}
