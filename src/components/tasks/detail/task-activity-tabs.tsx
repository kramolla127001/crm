import {useMemo,useRef,useState,type KeyboardEvent} from "react";
import {CommentPhotoGrid} from "@/components/tasks/detail/comment-photos";
import {Tabs,TabsContent,TabsList,TabsTrigger} from "@/components/ui/tabs";
import {TaskActivityEntry} from "@/components/tasks/detail/task-activity-entry";
import {EventHistoricalMedia,versionForHistoryEvent} from "@/components/tasks/detail/task-history-media";
import {flattenStageComments,flattenTaskHistory,historyLogRecords} from "@/lib/task-activity";
import type {ActivityEntry,ActivityStage} from "@/lib/task-activity";
import type {AssetSlot,AssetVersion,Profile,TaskStageComment} from "@/lib/types";

export function TaskActivityTabs({
 stages,historyStages,logStages,canReadHistory,canReadLogs,historyLoading=false,logsLoading=false,historyError=false,logsError=false,
 profiles,roleNames,slots,stageComments,canReadComments,onOpenPhoto,
}:{
 stages:readonly ActivityStage[];
 historyStages:readonly ActivityStage[];
 logStages:readonly ActivityStage[];
 canReadHistory:boolean;
 canReadLogs:boolean;
 historyLoading?:boolean;
 logsLoading?:boolean;
 historyError?:boolean;
 logsError?:boolean;
 profiles:ReadonlyMap<string,Profile>;
 roleNames?:ReadonlyMap<string,string> | undefined;
 slots:readonly AssetSlot[];
 stageComments:readonly TaskStageComment[];
 canReadComments:boolean;
 onOpenPhoto:(version:AssetVersion)=>void;
}) {
 // No bottom tab is selected when the task modal first opens.
 const [selectedTab,setSelectedTab]=useState("none");
 // Radix selects a different tab on mouse down, before its click handler.
 // Remember what was active at the beginning of a pointer gesture so clicking
 // a new tab opens it, while clicking the already active tab closes it.
 const pointerStartSelection=useRef<string|null>(null);
 const onTabClick=(tab:"history"|"comments"|"logs")=>{
  const previous=pointerStartSelection.current;
  pointerStartSelection.current=null;
  setSelectedTab(current=>(previous??current)===tab?"none":tab);
 };
 const rememberPointerSelection=()=>{pointerStartSelection.current=selectedTab;};
 const resetPointerSelection=()=>{pointerStartSelection.current=null;};
 const onTabKeyDown=(event:KeyboardEvent<HTMLButtonElement>,tab:"history"|"comments"|"logs")=>{
  if(event.key!=="Enter"&&event.key!==" ")return;
  // Radix Tabs activates keyboard triggers via onKeyDown instead of onClick.
  // Prevent its default activation so a second Enter/Space can close the tab.
  event.preventDefault();
  pointerStartSelection.current=null;
  setSelectedTab(current=>current===tab?"none":tab);
 };
 const history=useMemo(()=>canReadHistory?flattenTaskHistory(
  historyStages,entry=>versionForHistoryEvent(entry,slots)?.version.created_at,
 ):[],[historyStages,slots,canReadHistory]);
 const comments=useMemo(()=>canReadComments?flattenStageComments(stages,stageComments):[],[stages,stageComments,canReadComments]);
 const logText=useMemo(()=>canReadLogs?JSON.stringify(historyLogRecords(
  flattenTaskHistory(logStages,entry=>versionForHistoryEvent(entry,slots)?.version.created_at),
 ),null,2):"[]",[logStages,slots,canReadLogs]);

 const renderPhotoMedia=(entry:ActivityEntry & {groupedUploads?:readonly ActivityEntry[]})=>{
  const photos=(entry.groupedUploads??[entry])
   .map(upload=>versionForHistoryEvent(upload,slots))
   .filter((photo):photo is NonNullable<typeof photo>=>photo!==null);
  if(!photos.length)return null;
  return <div className="mt-2 flex flex-wrap items-start gap-3" aria-label="Фотографии события">
   {photos.map(photo=><EventHistoricalMedia key={photo.version.id}
    item={photo} onOpen={onOpenPhoto}/>)}
  </div>;
 };

 // Content opens upward into a capped, independently scrollable panel. The
 // navigation bar is always the final element at the bottom of the modal.
 return <Tabs value={selectedTab} onValueChange={setSelectedTab}
  className="flex min-w-0 flex-col" aria-label="Вкладки активности заявки">
  {canReadHistory&&<TabsContent value="history" className="mb-2 mt-0 max-h-[42dvh] min-h-0 overflow-y-auto overscroll-contain">
   {historyLoading?<p className="rounded-lg border p-4 text-sm text-muted-foreground">Загружаем историю…</p>
    :historyError?<p role="alert" className="rounded-lg border p-4 text-sm text-destructive">Не удалось загрузить историю заявки.</p>
    :history.length
    ?<div className="rounded-xl border border-border/80 bg-card/70 px-4 py-3" aria-label="Общая история заявки">
      {history.map(({stage_id,entry})=><TaskActivityEntry
       key={stage_id+":"+entry.id} item={entry} profiles={profiles} showStatus media={renderPhotoMedia(entry)}/>)}
     </div>
    :<p className="rounded-lg border p-4 text-sm text-muted-foreground">Событий пока нет.</p>}
  </TabsContent>}
  <TabsContent value="comments" className="mb-2 mt-0 max-h-[42dvh] min-h-0 space-y-3 overflow-y-auto overscroll-contain">
   {!canReadComments
    ?<p className="rounded-lg border p-4 text-sm text-muted-foreground">Комментарии недоступны для вашей роли.</p>
    :<>
     {comments.length
      ?<div className="rounded-xl border border-border/80 bg-card/70 px-4 py-3" aria-label="Комментарии всех этапов">
       {comments.map(({stage_id,entry})=><TaskActivityEntry
        key={stage_id+":"+entry.id} item={entry} profiles={profiles} roleNames={roleNames} showStatus
        media={<CommentPhotoGrid photos={stageComments.find(comment=>comment.id===entry.id)?.photos}/>}/>)}
      </div>
      :<p className="rounded-lg border p-4 text-sm text-muted-foreground">Комментариев по этапам пока нет.</p>}
    </>}
  </TabsContent>
  {canReadLogs&&<TabsContent value="logs" className="mb-2 mt-0 max-h-[42dvh] min-h-0 overflow-y-auto overscroll-contain">
   {logsLoading?<p className="rounded-lg border p-4 text-sm text-muted-foreground">Загружаем логи…</p>
    :logsError?<p role="alert" className="rounded-lg border p-4 text-sm text-destructive">Не удалось загрузить логи заявки.</p>
    :<pre aria-label="JSON лог событий"
    className="whitespace-pre-wrap break-all rounded-xl border border-border/80 bg-card/70 p-4 font-mono text-xs leading-relaxed text-foreground">
    {logText}
   </pre>}
  </TabsContent>}
  <TabsList className="inline-flex h-auto w-fit max-w-full shrink-0 self-start justify-start gap-1 overflow-x-auto rounded-lg border border-border/80 p-1">
   {canReadHistory&&<TabsTrigger value="history" className="shrink-0"
    onPointerDownCapture={rememberPointerSelection}
    onPointerCancel={resetPointerSelection}
    onKeyDown={event=>onTabKeyDown(event,"history")}
    onClick={()=>onTabClick("history")}>История</TabsTrigger>}
   <TabsTrigger value="comments" className="shrink-0"
    onPointerDownCapture={rememberPointerSelection}
    onPointerCancel={resetPointerSelection}
    onKeyDown={event=>onTabKeyDown(event,"comments")}
    onClick={()=>onTabClick("comments")}>Комментарии</TabsTrigger>
   {canReadLogs&&<TabsTrigger value="logs" className="shrink-0"
    onPointerDownCapture={rememberPointerSelection}
    onPointerCancel={resetPointerSelection}
    onKeyDown={event=>onTabKeyDown(event,"logs")}
    onClick={()=>onTabClick("logs")}>Логи</TabsTrigger>}
  </TabsList>
 </Tabs>;
}
