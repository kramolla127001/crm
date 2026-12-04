import { useEffect, useRef, useState, type ChangeEvent, type ClipboardEvent, type DragEvent, type ReactNode } from "react";
import { Check, CheckCircle2, Clock3, Download, Eye, Loader2, Maximize2, RefreshCw, Trash2, TriangleAlert, X } from "lucide-react";
import { Button } from "@/components/ui/button";
import { DropdownMenu, DropdownMenuContent, DropdownMenuItem, DropdownMenuLabel, DropdownMenuSeparator, DropdownMenuTrigger } from "@/components/ui/dropdown-menu";
import { fmtDateTime } from "@/lib/format";
import { SignedAssetImage } from "@/components/tasks/signed-asset-image";
import { canChoosePhotoVersion, shouldShowPhotoReviewStatus } from "@/lib/material-gallery";
import { UploadProgressOverlay, type UploadItem } from "@/components/tasks/upload";
import { REVIEW_STATE_LABELS } from "@/lib/labels";
import { cn } from "@/lib/utils";
import type { AssetSlot, AssetVersion, Profile, ReviewState, TaskStatus } from "@/lib/types";

const reviewStyles: Record<ReviewState,string> = {
  pending:"border-tone-warn bg-tone-warn text-background ring-1 ring-tone-warn/75",
  approved:"border-tone-success bg-tone-success text-background ring-1 ring-tone-success/75",
  rejected:"border-tone-danger bg-tone-danger text-background ring-1 ring-tone-danger/75",
};

/** The photo reference applies here, to task materials, not to Kanban cards. */
export function TaskPhotoCard({
 slot, taskStatus, preview, canReplace, canRemove, replacing, profiles,
 selected=false, isCurrentStage=true, versionSelectionStatus, canRestoreVersion=false,
 onToggleSelect, onOpen, onDownload, onReplace, onRemove, onCancelReplacement, onViewVersion, onRestoreVersion,
}: {
 slot: AssetSlot;
 taskStatus: TaskStatus;
 /** Raw task status: the timeline may display rework under a unified review heading. */
 versionSelectionStatus?: TaskStatus;
 /** Historical stage cards must remain read-only even if their status was rework. */
 isCurrentStage?: boolean;
 /** The current user may upload a replacement of this asset in the active rework. */
 canRestoreVersion?: boolean;
 preview: ReactNode;
 canReplace: boolean;
 canRemove: boolean;
 selected?: boolean;
 onToggleSelect?: (()=>void)|undefined;
 replacing?: UploadItem | undefined;
 profiles: ReadonlyMap<string,Profile>;
 onOpen: (version:AssetVersion)=>void;
 onDownload: (version:AssetVersion)=>void;
 onReplace: (files:File[])=>void;
 onRemove: ()=>void;
 onCancelReplacement?: ((id: string) => void) | undefined;
 onViewVersion: (version:AssetVersion)=>void;
 onRestoreVersion?: (version:AssetVersion)=>Promise<void>;
}) {
 const fileInput = useRef<HTMLInputElement>(null);
 const [versionMenuOpen,setVersionMenuOpen]=useState(false);
 const [restoringVersionId,setRestoringVersionId]=useState<string|null>(null);
 const current=slot.current;
 const [displayedVersionId,setDisplayedVersionId]=useState<string|null>(null);
 useEffect(()=>{setDisplayedVersionId(null)},[slot.id,slot.current_version_id]);
 const showReviewStatus=shouldShowPhotoReviewStatus(slot.kind,taskStatus);
 // Highlight only a revised image that is awaiting review. The initial
 // submission (v1) remains neutral, even when the pending clock is shown.
 const pendingRevisedReview=showReviewStatus && slot.review_state==="pending" &&
  current!==null && current.version_number>=2;
 const versions=slot.versions.length
  ?[...slot.versions].sort((a,b)=>b.version_number-a.version_number)
  :slot.current?[slot.current]:[];
 // Keep references with only one version visually compact; show histories
 // whenever more than one version exists, regardless of asset type or stage.
 const supportsVersions=(slot.kind!=="manager_reference"&&slot.kind!=="stylist_reference") ||
  versions.length>1;
 const showVersionMenu=supportsVersions && versions.length>0;
 // Previewing is independent of the separate right to reselect a version.
 // Only the authorized current rework stage may change current_version_id.
 const canSelectVersion=isCurrentStage && canRestoreVersion && !!onRestoreVersion &&
  canChoosePhotoVersion(slot.kind,versionSelectionStatus??taskStatus,slot.review_state);
 useEffect(()=>{
  if(!showVersionMenu)setVersionMenuOpen(false);
 },[showVersionMenu]);
 const displayed=versions.find(v=>v.id===displayedVersionId&&!v.file_purged_at)??current;
 const restoring=restoringVersionId!==null;
 // A queued restore and an in-flight Storage upload both block repeat actions.
 const uploadBusy=restoring || (!!replacing && replacing.stage!=="error" && replacing.stage!=="done");
 const restoreVersion=(version:AssetVersion)=>{
  if(!canSelectVersion || restoring || uploadBusy || version.file_purged_at ||
     version.id===current?.id || !onRestoreVersion)return;
  setVersionMenuOpen(false);
  setDisplayedVersionId(version.id);
  setRestoringVersionId(version.id);
  // Select the existing object without another download or upload.
  void Promise.resolve().then(()=>onRestoreVersion(version))
   .catch(()=>setDisplayedVersionId(null))
   .finally(()=>setRestoringVersionId(null));
 };
 const rejected=slot.review_state==="rejected";
 const selectable=typeof onToggleSelect==="function";
 // Corrected photos switch to pending after upload, but may be corrected again
 // until this task is resubmitted for review. Use actual status in the unified UI.
 const actualStatus=versionSelectionStatus??taskStatus;
 const correctingPending=slot.review_state==="pending" &&
  ((slot.kind==="ai"&&actualStatus==="rework") ||
   (slot.kind==="design"&&actualStatus==="design_rework"));
 const onReworkStage=(slot.kind==="ai"&&actualStatus==="rework") ||
  (slot.kind==="design"&&actualStatus==="design_rework");
 const allowReplace=isCurrentStage&&canReplace&&supportsVersions&&!selectable&&
  (onReworkStage || (slot.kind==="test_screenshot"&&actualStatus==="testing"));
 const replaceFromPreview=allowReplace&&onReworkStage&&(rejected||correctingPending);
 const acceptReplacement=(files: File[])=>{
  const image=files.find(file=>file.type.startsWith("image/"));
  if(allowReplace&&!uploadBusy&&image)onReplace([image]);
 };
 const dropReplacement=(event:DragEvent<HTMLButtonElement>)=>{
  if(!replaceFromPreview)return;
  event.preventDefault();
  event.stopPropagation();
  acceptReplacement(Array.from(event.dataTransfer.files));
 };
 const pasteReplacement=(event:ClipboardEvent<HTMLButtonElement>)=>{
  if(!replaceFromPreview||uploadBusy)return;
  const files=Array.from(event.clipboardData.files);
  const images=files.length?files:Array.from(event.clipboardData.items).filter(item=>item.kind==="file").map(item=>item.getAsFile()).filter((file):file is File=>!!file);
  if(!images.some(file=>file.type.startsWith("image/")))return;
  // Do not also send the image to the gallery-wide Ctrl+V new-photo handler.
  event.preventDefault();
  event.stopPropagation();
  acceptReplacement(images);
 };
 if(!current||!displayed)return null;
 return (
  <article
   data-review-state={slot.review_state}
   data-selected={selectable?selected:undefined}
   className={cn(
    "min-w-0 overflow-hidden rounded-2xl border bg-card p-2.5 shadow-sm",
    selectable&&selected ? "border-primary/90 ring-2 ring-primary/40" :
    (showReviewStatus || (slot.kind==="ai" && ["rework","ready","design"].includes(taskStatus))
      || (slot.kind==="design" && ["design_rework","completed"].includes(taskStatus))) && slot.review_state==="approved"
      ? "border-tone-success/80 ring-1 ring-tone-success/25" :
    (showReviewStatus || (slot.kind==="ai" && ["rework","ready","design"].includes(taskStatus))
      || (slot.kind==="design" && ["design_rework","completed"].includes(taskStatus))) && rejected
      ? "border-tone-danger/90 ring-1 ring-tone-danger/30" :
    // The amber outline appears only while a revised photo (v2+) awaits review.
    // Initial pending photos are neutral; the pending status badge is unchanged.
    pendingRevisedReview
      ? "border-tone-warn/90 ring-1 ring-tone-warn/30" : "border-border/80",
   )}
  >
   <div className="relative aspect-[3/2] overflow-hidden rounded-xl bg-muted/30">
    {allowReplace&&<input
     ref={fileInput}
     type="file"
     className="sr-only"
     tabIndex={-1}
     aria-label={`Выбрать замену для ${current.filename}`}
     accept="image/jpeg,image/png,image/webp,image/gif"
     disabled={uploadBusy}
     onChange={(event:ChangeEvent<HTMLInputElement>)=>{
      const files=Array.from(event.currentTarget.files??[]);
      event.currentTarget.value="";
      acceptReplacement(files);
     }}
    />}
    <button
     type="button"
     disabled={uploadBusy}
     tabIndex={selectable?0:-1}
     aria-disabled={!selectable||uploadBusy}
     className={cn(
      "relative block h-full w-full overflow-hidden outline-none focus-visible:ring-2 focus-visible:ring-inset focus-visible:ring-ring",
      selectable ? "cursor-pointer" : "cursor-default",
     )}
     aria-pressed={selectable?selected:undefined}
     aria-label={selectable
      ? `${selected?"Снять выбор":"Выбрать"} фото ${current.filename}`
      : `Фотография ${displayed.filename}`}
     title={`Фото #${slot.slot_number} · ${displayed.filename}`}
     onClick={selectable?onToggleSelect:undefined}
     onDragOver={event=>{if(replaceFromPreview&&!uploadBusy){event.preventDefault();event.stopPropagation()}}}
     onDrop={dropReplacement}
     onPaste={pasteReplacement}
    >
     <span className={cn("block h-full w-full",(showReviewStatus&&rejected||replaceFromPreview&&rejected)&&"brightness-50")}>
      {displayed.id===current.id ? preview : <SignedAssetImage path={displayed.storage_path}
       alt={displayed.filename} className="h-full w-full object-cover"/>}
     </span>
     {restoring ? (
      <span className="pointer-events-none absolute inset-0 flex items-center justify-center gap-2 bg-media-overlay-strong px-2 text-center text-media-foreground">
       <Loader2 className="size-4 animate-spin" aria-hidden="true"/>
       <span className="text-xs font-semibold">Выбираем версию…</span>
      </span>
     ) : replaceFromPreview&&rejected ? (
      <span className="pointer-events-none absolute inset-0 flex items-center justify-center bg-media-overlay-subtle text-media-foreground">
       <TriangleAlert className="size-5" aria-hidden="true"/>
      </span>
     ) : showReviewStatus&&rejected ? (
      <span className="pointer-events-none absolute inset-0 flex flex-col items-center justify-center gap-1 bg-media-overlay-subtle px-2 text-center text-media-foreground">
       <TriangleAlert className="size-5" aria-hidden="true"/>
       <span className="text-xs font-semibold">Необходимо заменить</span>
      </span>
     ) : null}
    </button>
    {(supportsVersions||showReviewStatus)&&<div
     data-testid="photo-badge-stack"
     className="pointer-events-none absolute left-2 top-2 z-10 flex flex-col items-center gap-1"
    >
     {supportsVersions&&(showVersionMenu ? (
      <DropdownMenu open={versionMenuOpen} onOpenChange={setVersionMenuOpen}>
       <DropdownMenuTrigger asChild>
        <button type="button" data-testid="photo-version-badge"
         disabled={uploadBusy}
         aria-label={`${canSelectVersion?"Выбрать версию":"Просмотреть версии"} фото ${displayed.filename}`}
         title={canSelectVersion?"Выбрать версию для повторной проверки":"Просмотреть историю версий фотографии"}
         className="pointer-events-auto rounded-md border border-accent-border/50 bg-popover/90 px-1.5 py-0.5 text-[10px] font-semibold leading-tight text-popover-foreground shadow-sm hover:bg-accent focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-primary disabled:opacity-60"
        >v{displayed.version_number}</button>
       </DropdownMenuTrigger>
       <DropdownMenuContent side="right" align="start" sideOffset={8}
        collisionPadding={8} className="z-[100] max-h-72 w-64 overflow-y-auto">
        <DropdownMenuLabel>Версии фотографии</DropdownMenuLabel>
        <DropdownMenuSeparator/>
        {versions.map(version=>{
         const selectableVersion=canSelectVersion && !uploadBusy &&
          !version.file_purged_at && version.id!==current.id;
         const author=version.author_name ?? (version.created_by
          ?profiles.get(version.created_by)?.full_name ?? "Сотрудник не найден"
          :"Автор не указан");
         return <DropdownMenuItem key={version.id}
          disabled={!!version.file_purged_at || restoring}
          className={cn("items-start gap-2 py-2",selectableVersion?"cursor-pointer":"cursor-default")}
          onSelect={()=>{
           if(version.file_purged_at || restoring)return;
           // Clicking a version in history opens its viewer on read-only
           // stages. Only a permitted rework stage may reselect it as current.
           if(selectableVersion)restoreVersion(version);
           else{
            setVersionMenuOpen(false);
            onViewVersion(version);
           }
          }}
          aria-label={version.file_purged_at
           ? `Версия ${version.version_number} удалена по сроку хранения`
           : version.id===current.id ? `Текущая версия ${version.version_number} файла ${version.filename}, автор: ${author}`
           : selectableVersion
            ? `Выбрать версию ${version.version_number} файла ${version.filename} для повторной проверки, автор: ${author}`
            : `Версия ${version.version_number} файла ${version.filename} доступна только для просмотра, автор: ${author}`}>
          <span className="flex min-w-0 flex-1 flex-col gap-0.5">
           <span className="flex items-center gap-1.5 text-sm font-semibold">
            v{version.version_number}
            {version.id===current.id&&<span className="text-xs font-normal text-muted-foreground">(текущая)</span>}
           </span>
           <span className="truncate text-xs text-muted-foreground" title={author}>Автор: {author}</span>
           <span className="text-[11px] text-muted-foreground">{fmtDateTime(version.created_at)}</span>
           {!version.file_purged_at&&!selectableVersion&&version.id!==current.id&&
            <span className="text-[11px] text-muted-foreground">Только просмотр</span>}
           {version.file_purged_at&&<span role="note" className="flex items-center gap-1 text-[11px] font-medium text-tone-warn"><TriangleAlert className="size-3.5 shrink-0" aria-hidden="true"/>Файл удалён по сроку хранения</span>}
          </span>
          {version.id===current.id&&<Check className="mt-1 size-3.5 shrink-0 text-primary" aria-hidden="true"/>}
          {!version.file_purged_at&&<button type="button"
           title={`Открыть версию ${version.version_number} в просмотре`}
           aria-label={`Просмотреть версию ${version.version_number} файла ${version.filename}`}
           className="ml-auto mt-0.5 flex size-7 shrink-0 items-center justify-center rounded-md text-muted-foreground hover:bg-accent hover:text-foreground focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-primary"
           onKeyDown={event=>{if(event.key==="Enter"||event.key===" ")event.stopPropagation();}}
           onClick={event=>{
            event.preventDefault();
            event.stopPropagation();
            setVersionMenuOpen(false);
            onViewVersion(version);
           }}>
           <Eye className="size-4" aria-hidden="true"/>
          </button>}
         </DropdownMenuItem>;
        })}
       </DropdownMenuContent>
      </DropdownMenu>
     ) : (
      <span data-testid="photo-version-badge"
       className="rounded-md border border-accent-border/50 bg-popover/90 px-1.5 py-0.5 text-[10px] font-semibold leading-tight text-media-foreground shadow-sm"
      >v{current.version_number}</span>
     ))}
     {showReviewStatus&&<span
      data-testid="photo-review-badge"
      role="img"
      aria-label={`Статус изображения: ${REVIEW_STATE_LABELS[slot.review_state]}`}
      title={REVIEW_STATE_LABELS[slot.review_state]}
      className={cn("inline-flex size-5 items-center justify-center rounded-md border shadow-md",reviewStyles[slot.review_state])}
     >
      {slot.review_state==="pending"?<Clock3 className="size-3.5" strokeWidth={2.5} aria-hidden="true"/>:slot.review_state==="approved"?<CheckCircle2 className="size-3.5" strokeWidth={2.5} aria-hidden="true"/>:<TriangleAlert className="size-3.5" strokeWidth={2.5} aria-hidden="true"/>}
     </span>}
    </div>}
    <button
     type="button"
     title="Открыть фотографию"
     aria-label={`Просмотреть фото ${displayed.filename}`}
     className="absolute right-2 top-2 z-10 flex size-6 items-center justify-center rounded-md border border-accent-border/50 bg-popover/90 text-popover-foreground shadow-sm hover:bg-accent focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-primary"
     disabled={uploadBusy||!!displayed.file_purged_at}
     onClick={()=>{if(!displayed.file_purged_at)onOpen(displayed)}}
    ><Maximize2 className="size-3.5" aria-hidden="true"/></button>
    {replacing&&<UploadProgressOverlay item={replacing}/>} 
   </div>
   <div className="mt-2 flex min-h-8 items-center justify-end gap-0.5">
    {allowReplace&&<Button type="button" size="icon" variant="ghost"
     className="size-7" disabled={uploadBusy}
     title="Заменить фотографию"
     aria-label={`Заменить фотографию ${displayed.filename}`}
     onClick={()=>fileInput.current?.click()}>
     <RefreshCw className="size-4" aria-hidden="true"/>
    </Button>}
    <Button type="button" size="icon" variant="ghost" className="size-7"
     disabled={uploadBusy||!!displayed.file_purged_at} title={displayed.file_purged_at?"Файл удалён по сроку хранения":"Скачать фотографию"}
     aria-label={`Скачать фото ${displayed.filename}`}
     onClick={()=>{if(!displayed.file_purged_at)onDownload(displayed)}}>
     <Download className="size-4" aria-hidden="true"/>
    </Button>
    {uploadBusy&&replacing?
     <Button type="button" size="icon" variant="ghost"
      className="size-7" disabled={replacing.stage==="register"||!onCancelReplacement}
      title={replacing.stage==="register"?"Сохранение…":"Отменить загрузку"}
      aria-label={`Отменить загрузку ${replacing.name}`}
      onClick={()=>onCancelReplacement?.(replacing.id)}>
      <X className="size-4" aria-hidden="true"/>
     </Button>
    :isCurrentStage&&canRemove&&<Button type="button" size="icon" variant="ghost"
      className="size-7 text-muted-foreground hover:text-destructive"
      title="Удалить фотографию" aria-label={`Удалить фото ${current.filename}`}
      onClick={onRemove}>
      <Trash2 className="size-4" aria-hidden="true"/>
     </Button>}
   </div>
  </article>
 );
}
