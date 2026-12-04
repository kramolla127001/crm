import {useEffect,useMemo,useRef,useState,type KeyboardEvent} from "react";
import {useQuery,useQueryClient} from "@tanstack/react-query";
import {Lock,PanelRightClose,PanelRightOpen,X} from "lucide-react";
import {fetchPhaseArchive,qk,signedUrl,type PhaseArchiveSummary} from "@/lib/api";
import {ARCHIVE_PHASE_LABELS,archiveSnapshotTask,archiveStatusLabel,groupArchivedPhotoVersions,type ArchivedPhoto} from "@/lib/phase-archive-view";
import {archiveTimelineStages,archivePhotosForStage,archiveStageCommentsForStage} from "@/lib/phase-archive-history";
import {frozenArchiveRows} from "@/lib/workflow-columns";
import {fmtDateTime} from "@/lib/format";
import {hasPermission} from "@/lib/permissions";
import {ASSET_KIND_LABELS} from "@/lib/labels";
import {flattenTaskHistory,latestStageVisits,type ActivityStage} from "@/lib/task-activity";
import {TaskActivityEntry} from "@/components/tasks/detail/task-activity-entry";
import {CommentPhotoGrid} from "@/components/tasks/detail/comment-photos";
import {ArchivePhotoCard} from "@/components/tasks/archive-photo-card";
import {PHOTO_DETAIL_GRID_CLASS} from "@/components/tasks/upload";
import {ImageLightbox} from "@/components/image-lightbox";
import {TaskDetailsPanel} from "@/components/tasks/detail/task-details-panel";
import {TaskModalLayout} from "@/components/tasks/detail/task-modal-layout";
import {TaskActivityFeed} from "@/components/tasks/detail/task-activity-feed";
import {Badge} from "@/components/ui/badge";
import {Button} from "@/components/ui/button";
import {Dialog,DialogClose,DialogContent,DialogHeader,DialogTitle} from "@/components/ui/dialog";
import {Tabs,TabsContent,TabsList,TabsTrigger} from "@/components/ui/tabs";
import type {Category,Profile,TaskCommentPhoto} from "@/lib/types";

type ArchiveRecord=Record<string,unknown>;
type LightboxPhoto={path:string;url:string;name:string;items?:ArchivedPhoto[];index?:number};

/** Captured comment attachments are read-only and never fetched from the live task. */
function capturedCommentPhotos(row:ArchiveRecord):TaskCommentPhoto[] {
 return Array.isArray(row["photos"])?row["photos"].flatMap(value=>{
  if(!value||typeof value!=="object"||Array.isArray(value))return [];
  const photo=value as ArchiveRecord;
  return typeof photo["storage_path"]==="string"&&typeof photo["filename"]==="string"
   ?[{
    ...(typeof photo["id"]==="string"?{id:photo["id"]}:{}),
    storage_path:photo["storage_path"],filename:photo["filename"],
    mime_type:typeof photo["mime_type"]==="string"?photo["mime_type"]:"image/jpeg",
    byte_size:typeof photo["byte_size"]==="number"?photo["byte_size"]:0,
   }]:[];
 }):[];
}

function readable(value:unknown):string {
 if(value==null||value==="")return "—";
 if(typeof value==="string"&&/^\d{4}-\d{2}-\d{2}/.test(value))return fmtDateTime(value);
 if(typeof value==="boolean")return value?"Да":"Нет";
 return typeof value==="string"||typeof value==="number"?String(value):"—";
}

function ArchiveActivityDock({
 stages,comments,profiles,canReadHistory,canReadComments,
}:{
 stages:readonly ActivityStage[];
 comments:ArchiveRecord[];
 profiles:ReadonlyMap<string,Profile>;
 canReadHistory:boolean;
 canReadComments:boolean;
}) {
 const history=useMemo(()=>flattenTaskHistory(stages),[stages]);
 const [tab,setTab]=useState("none");
 const selectedBeforePointer=useRef<string|null>(null);
 const activate=(next:"history"|"comments")=>{
  const previous=selectedBeforePointer.current;
  selectedBeforePointer.current=null;
  setTab(current=>(previous??current)===next?"none":next);
 };
 const onKeyDown=(event:KeyboardEvent<HTMLButtonElement>,next:"history"|"comments")=>{
  if(event.key!=="Enter"&&event.key!==" ")return;
  event.preventDefault();
  selectedBeforePointer.current=null;
  setTab(current=>current===next?"none":next);
 };
 if(!canReadHistory&&!canReadComments)return null;
 return <Tabs value={tab} onValueChange={setTab}
  className="flex min-w-0 flex-col" aria-label="Архивные вкладки активности">
  {canReadHistory&&<TabsContent value="history" className="mb-2 mt-0 max-h-[42dvh] overflow-y-auto">
   <div className="space-y-1 rounded-xl border border-border/80 bg-card/70 p-3" aria-label="История архивной заявки">
    {history.length===0?<p className="text-sm text-muted-foreground">Событий до завершения этапа нет.</p>:
     history.map(({stage_id,entry})=><TaskActivityEntry key={stage_id+":"+entry.id}
      item={entry} profiles={profiles} showStatus/>)}
   </div>
  </TabsContent>}
  {canReadComments&&<TabsContent value="comments" className="mb-2 mt-0 max-h-[42dvh] overflow-y-auto">
   <div className="space-y-2 rounded-xl border border-border/80 bg-card/70 p-3" aria-label="Комментарии архивной заявки">
    {comments.length===0?<p className="text-sm text-muted-foreground">Комментариев до завершения этапа нет.</p>:
     comments.map((comment,i)=><article key={String(comment["id"]??i)}
      className="rounded-lg border border-border/70 bg-background/50 p-3 text-sm">
      <p className="whitespace-pre-wrap break-words">{readable(comment["body"]??comment["text"])}</p>
      <CommentPhotoGrid photos={capturedCommentPhotos(comment)}/>
      <p className="mt-2 text-xs text-muted-foreground">{readable(comment["created_at"])}</p>
     </article>)}
   </div>
  </TabsContent>}
  <TabsList className="inline-flex h-auto w-fit shrink-0 self-start gap-1 rounded-lg border border-border/80 p-1">
   {canReadHistory&&<TabsTrigger value="history"
    onPointerDownCapture={()=>{selectedBeforePointer.current=tab;}}
    onKeyDown={event=>onKeyDown(event,"history")}
    onClick={()=>activate("history")}>История</TabsTrigger>}
   {canReadComments&&<TabsTrigger value="comments"
    onPointerDownCapture={()=>{selectedBeforePointer.current=tab;}}
    onKeyDown={event=>onKeyDown(event,"comments")}
    onClick={()=>activate("comments")}>Комментарии</TabsTrigger>}
  </TabsList>
 </Tabs>;
}

/** Archive detail is a captured, read-only task modal. Never query or mutate the live task. */
export function PhaseArchiveDialog({
 archive,onClose,profiles=[],me,
}:{
 archive:PhaseArchiveSummary|null;
 onClose:()=>void;
 profiles?:readonly Profile[];
 me?:Profile;
}) {
 const queryClient=useQueryClient();
 const runId=archive?.run_id;
 const [preview,setPreview]=useState<LightboxPhoto|null>(null);
 const [previewBusy,setPreviewBusy]=useState(false);
 const previewRequest=useRef(0);
 const [photoError,setPhotoError]=useState<string|null>(null);
 const [detailsOpen,setDetailsOpen]=useState(true);

 useEffect(()=>{
  previewRequest.current++;
  setPreview(null);
  setPhotoError(null);
  setDetailsOpen(typeof window==="undefined"||typeof window.matchMedia!=="function"||!window.matchMedia("(max-width: 767px)").matches);
 },[runId]);

 // Archive permissions may change while the user stays signed in.
 // Partition and promptly discard protected snapshots instead of caching them forever.
 const permissionKey=me?[me.id,me.role,[...(me.permissions??[])].sort().join(",")].join(":"):"anonymous";
 const detail=useQuery({
  queryKey:["phase_archive",permissionKey,runId],
  queryFn:()=>fetchPhaseArchive(runId!),
  enabled:!!runId,
  staleTime:0,
  gcTime:0,
  refetchOnMount:"always",
 });
 const data=detail.data;
 const categories=queryClient.getQueryData<Category[]>(qk.categories)??[];
 const task=useMemo(()=>archive&&data?archiveSnapshotTask(archive,data,profiles,categories):null,
  [archive,data,profiles,categories]);
 const events=useMemo(()=>data?frozenArchiveRows(
  data.event_snapshot?.events,data.captured_at,data.event_cutoff_id):[],[data]);
 const comments=useMemo(()=>data?frozenArchiveRows([
  ...(data.event_snapshot?.comments??[]),
  ...(data.event_snapshot?.stage_comments??[]),
 ],data.captured_at):[],[data]);
 const stages=useMemo(()=>data?archiveTimelineStages(data):[],[data]);
 // Keep every visit in the frozen audit and chronological photo boundaries,
 // but render only the most recent visit to each status as a stage accordion.
 const visibleStages=useMemo(()=>latestStageVisits(stages),[stages]);
 const stageGroups=useMemo(()=>{
  const order=["manager_reference","stylist_reference","ai","design","test_screenshot"];
  return new Map(visibleStages.map(stage=>{
   const photos=data?archivePhotosForStage(stages,stage,data):[];
   const kinds=[...new Set(photos.map(photo=>photo.kind))]
    .sort((a,b)=>(order.indexOf(a)<0?99:order.indexOf(a))-(order.indexOf(b)<0?99:order.indexOf(b)));
   return [stage.id,kinds.map(kind=>({
    kind,items:groupArchivedPhotoVersions(photos.filter(photo=>photo.kind===kind)),
   }))] as const;
  }));
 },[visibleStages,stages,data]);
 const stageComments=useMemo(()=>new Map(visibleStages.map(stage=>[
  stage.id,data?archiveStageCommentsForStage(stages,stage,data):[],
 ] as const)),[visibleStages,stages,data]);
 const canReadHistory=me?hasPermission(me,"history.view"):events.length>0;
 const canReadComments=me?hasPermission(me,"comments.view"):comments.length>0;
 const profileMap=useMemo(()=>new Map(profiles.map(profile=>[profile.id,profile])),[profiles]);
 const openArchivePhoto=(items:ArchivedPhoto[],index:number,selected?:ArchivedPhoto)=>{
  const photo=selected??items[index];
  if(!photo)return;
  if(photo.file_purged_at){setPhotoError("Эта версия фотографии удалена по сроку хранения");return;}
  const request=++previewRequest.current;
  setPhotoError(null);
  setPreviewBusy(true);
  void signedUrl(photo.path).then(url=>{
   if(request===previewRequest.current)setPreview({
    path:photo.path,name:photo.filename,url,items,index,
   });
  }).catch(()=>{
   if(request===previewRequest.current)setPhotoError("Не удалось открыть сохранённую версию фотографии");
  }).finally(()=>{
   if(request===previewRequest.current)setPreviewBusy(false);
  });
 };
 const closePhoto=()=>{
  previewRequest.current++;
  setPreview(null);
  setPreviewBusy(false);
 };
 const downloadArchivePhoto=(photo:ArchivedPhoto)=>{
  if(photo.file_purged_at){setPhotoError("Эта версия фотографии удалена по сроку хранения");return;}
  void signedUrl(photo.path,photo.filename).then(url=>{
   const anchor=document.createElement("a");
   anchor.href=url;anchor.rel="noopener noreferrer";anchor.target="_blank";anchor.click();
  }).catch(()=>setPhotoError("Не удалось скачать архивную фотографию"));
 };
 const close=()=>{
  closePhoto();
  setPhotoError(null);
  onClose();
 };

 return <>
  <Dialog open={!!archive} onOpenChange={open=>{if(!open)close();}}>
   <DialogContent hideCloseButton aria-describedby={undefined}
    className="flex h-[100dvh] max-h-[100dvh] w-full max-w-none flex-col gap-0 overflow-hidden p-0 sm:h-[94dvh] sm:max-h-[94dvh] sm:w-[95vw] sm:max-w-[1500px] sm:rounded-xl">
    <DialogHeader className="flex shrink-0 flex-row items-center gap-3 space-y-0 border-b px-4 py-3 text-left sm:px-6">
     <DialogTitle className="mr-auto min-w-0 flex-1 truncate text-xs font-medium leading-5 text-muted-foreground sm:text-sm">
      Заявка №{archive?.number} · {task?.category?.name??archive?.ld_article??"Без категории"}
     </DialogTitle>
     {archive&&<Badge variant="success" className="shrink-0">{ARCHIVE_PHASE_LABELS[archive.phase]} · Готово</Badge>}
     <span data-archive-readonly className="hidden shrink-0 items-center gap-1.5 text-xs text-muted-foreground sm:inline-flex">
      <Lock className="size-3.5" aria-hidden="true"/>Только просмотр
     </span>
     {task&&<Button type="button" variant="ghost" size="sm"
      aria-controls="archive-details-rail" aria-expanded={detailsOpen}
      aria-label={detailsOpen?"Скрыть сведения":"Показать сведения"}
      onClick={()=>setDetailsOpen(value=>!value)}>
      {detailsOpen?<PanelRightClose className="size-4"/>:<PanelRightOpen className="size-4"/>}
      <span className="hidden sm:inline">Сведения</span>
     </Button>}
     <DialogClose asChild><Button variant="outline" size="icon" aria-label="Закрыть архивную заявку" className="size-8 shrink-0">
      <X className="size-4" aria-hidden="true"/>
     </Button></DialogClose>
    </DialogHeader>
    <TaskModalLayout
     activityDock={data&&archive&&(canReadHistory||canReadComments)?
      <ArchiveActivityDock key={archive.run_id} stages={stages} comments={comments}
       profiles={profileMap} canReadHistory={canReadHistory}
       canReadComments={canReadComments}/>:undefined}
     rail={task&&archive&&detailsOpen?<aside id="archive-details-rail" aria-label="Сведения архивной заявки"
      className="absolute inset-y-0 right-0 z-20 flex w-full min-h-0 flex-col overflow-y-auto border-l bg-background shadow-xl sm:w-[340px] md:relative md:shrink-0 md:shadow-none lg:w-[370px]">
      <TaskDetailsPanel key={archive.run_id} task={task} archiveStageLabel={archiveStatusLabel(archive)}
       getEditor={()=>undefined}/>
     </aside>:null}>
     <div className="space-y-6">
      {detail.isPending?<p className="text-sm text-muted-foreground">Загружаем архив заявки…</p>
      :detail.error?<p role="alert" className="text-sm text-destructive">
       Не удалось загрузить архив: {detail.error instanceof Error?detail.error.message:"ошибка"}
      </p>
      :!data||!task||!archive||!stages.length?<p className="text-sm text-muted-foreground">Архив недоступен для вашей роли.</p>
      :<>
       <div className="flex flex-wrap items-center justify-between gap-3 rounded-xl border border-border/80 bg-card/60 px-4 py-3">
        <div className="flex min-w-0 items-center gap-2">
         <Lock className="size-4 shrink-0 text-muted-foreground" aria-hidden="true"/>
         <div>
          <p className="text-sm font-semibold">Завершённый этап · только просмотр</p>
          <p className="text-xs text-muted-foreground">
           {fmtDateTime(archive.captured_at)}
          </p>
         </div>
        </div>
        <Badge variant="success">Готово</Badge>
       </div>
       <section aria-label="Этапы архивной заявки" className="space-y-4">
        <h2 className="text-sm font-semibold">Этапы заявки</h2>
        <TaskActivityFeed key={archive.run_id} stages={visibleStages} profiles={profileMap}
         renderStageMedia={(visit,index)=>{
          const grouped=stageGroups.get(visit.id)??[];
          return grouped.length===0 && (index!==0||!photoError) ? null : (
          <div className="space-y-5" aria-label="Фотографии этапа">
           {grouped.map(group=><section key={group.kind} className="space-y-3" aria-label={ASSET_KIND_LABELS[group.kind as keyof typeof ASSET_KIND_LABELS]??group.kind}>
             <div className="flex items-center justify-between gap-2">
              <h3 className="text-sm font-semibold">{ASSET_KIND_LABELS[group.kind as keyof typeof ASSET_KIND_LABELS]??"Материалы"}</h3>
              <span className="text-xs text-muted-foreground">{group.items.length} фото</span>
             </div>
             <div className={PHOTO_DETAIL_GRID_CLASS}>
              {group.items.map((item,photoIndex)=>
               <ArchivePhotoCard key={item.slotKey} photo={item.photo} versions={item.versions}
                taskId={archive.task_id} slotNumber={photoIndex+1}
                profiles={profileMap}
                onOpen={version=>openArchivePhoto(
                 group.items.map(card=>card.photo),photoIndex,version)}
                onDownload={downloadArchivePhoto}/>
              )}
             </div>
            </section>)}
           {index===0&&photoError&&<p role="alert" className="text-xs text-destructive">{photoError}</p>}
          </div>
         )}}
         renderStageComments={visit=>{
          if(!canReadComments)return null;
          const scoped=stageComments.get(visit.id)??[];
          return <section className="space-y-2 border-t border-border/70 px-4 py-3"
           aria-label="Комментарии этапа">
           <h3 className="text-xs font-semibold text-muted-foreground">Комментарии ({scoped.length})</h3>
           {scoped.length===0?<p className="text-xs text-muted-foreground">Комментариев нет.</p>:
            scoped.map((comment,i)=><div key={String(comment["id"]??i)}
             className="rounded-lg border border-border/60 bg-background/60 p-3 text-sm">
             <p className="whitespace-pre-wrap break-words">{readable(comment["body"]??comment["text"])}</p>
             <CommentPhotoGrid photos={capturedCommentPhotos(comment)}/>
             <p className="mt-2 text-xs text-muted-foreground">{readable(comment["created_at"])}</p>
            </div>)}
          </section>;
         }}
        />
       </section>

      </>}
     </div>
    </TaskModalLayout>
   </DialogContent>
  </Dialog>
  <ImageLightbox url={preview?.url??null} name={preview?.name??"Архивная фотография"}
   sourcePath={preview?.path} onClose={closePhoto}
   position={preview?.index??0} total={preview?.items?.length??1} busy={previewBusy}
   onPrevious={preview?.items && preview.items.length>1
    ?()=>openArchivePhoto(preview.items!, (preview.index??0)-1):undefined}
   onNext={preview?.items && preview.items.length>1
    ?()=>openArchivePhoto(preview.items!, (preview.index??0)+1):undefined}
   />
 </>;
}
