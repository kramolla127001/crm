import {TaskPhotoCard} from "@/components/tasks/task-photo-card";
import {SignedAssetImage} from "@/components/tasks/signed-asset-image";
import {TriangleAlert} from "lucide-react";
import type {ArchivedPhoto} from "@/lib/phase-archive-view";
import type {AssetKind,AssetSlot,AssetVersion,Profile,TaskStatus} from "@/lib/types";

/** One archived slot, with all versions available for read-only inspection. */
export function ArchivePhotoCard({
 photo,versions=[photo],taskId,slotNumber,profiles,onOpen,onDownload,
}:{
 photo:ArchivedPhoto;
 versions?:readonly ArchivedPhoto[];
 taskId:string;
 slotNumber:number;
 profiles:ReadonlyMap<string,Profile>;
 onOpen:(version:ArchivedPhoto)=>void;
 onDownload:(version:ArchivedPhoto)=>void;
}) {
 const supportedKinds:readonly string[]=[
  "manager_reference","stylist_reference","ai","design","test_screenshot",
 ];
 const kind:AssetKind=supportedKinds.includes(photo.kind)
  ?photo.kind as AssetKind:"manager_reference";
 const status:TaskStatus=kind==="ai"?"in_progress":
  kind==="design"?"design":kind==="test_screenshot"?"testing":
  kind==="stylist_reference"?"stylist":"to_do";
 const slotId=photo.slot_id??"archive:"+photo.id;
 const toVersion=(row:ArchivedPhoto):AssetVersion=>({
  id:row.id,
  slot_id:slotId,
  version_number:row.version??1,
  storage_path:row.path,
  filename:row.filename,
  mime_type:null,
  created_at:row.created_at??"",
  created_by:row.created_by??null,
  file_purged_at:row.file_purged_at??null,
 });
 const originals=new Map(versions.map(version=>[version.id,version]));
 const current=toVersion(photo);
 const slot:AssetSlot={
  id:slotId,
  task_id:taskId,
  kind,
  slot_number:slotNumber,
  review_state:"pending",
  current_version_id:current.id,
  created_at:current.created_at,
  versions:versions.map(toVersion),
  current,
 };
 const original=(version:AssetVersion)=>originals.get(version.id)??photo;
 return <TaskPhotoCard
  slot={slot}
  taskStatus={status}
  isCurrentStage={false}
  canRestoreVersion={false}
  canReplace={false}
  canRemove={false}
  profiles={profiles}
  preview={photo.file_purged_at
   ?<div role="note" className="flex h-full flex-col items-center justify-center gap-1 bg-muted/40 p-3 text-center text-tone-warn"><TriangleAlert className="size-5" aria-hidden="true"/><span className="text-xs">Файл удалён по сроку хранения</span></div>
   :<SignedAssetImage path={photo.path} alt={photo.filename}
     className="h-full w-full object-cover"/>}
  onOpen={version=>onOpen(original(version))}
  onDownload={version=>onDownload(original(version))}
  onReplace={()=>{}}
  onRemove={()=>{}}
  onViewVersion={version=>onOpen(original(version))}
 />;
}
