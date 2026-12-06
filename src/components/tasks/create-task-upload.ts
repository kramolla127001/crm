import { useCallback, useEffect, useRef, useState } from "react";
import { gateway, uploadCreationDraftImage } from "@/lib/local-client";
import { MAX_CREATION_PHOTOS, selectPhotoUploadBatch } from "@/lib/upload-limits";
import { toast } from "@/lib/toast";
import { optimizeImageForStorage } from "@/lib/image-optimization";
import type { UploadItem } from "./upload";

type DraftResponse={draft_id:string};
type DraftItem=UploadItem;
const failure=(error:unknown)=>
 error instanceof Error ? error.message : "Не удалось загрузить фотографию";

/** The task does not exist until Commit. Photos are uploaded as soon as they
 * are selected, into final task/slot paths reserved by a private draft.
 * Uncommitted files are removed on cancel or component unmount.
 */
export function useCreationDraftUploads(){
 const [items,setItems]=useState<DraftItem[]>([]);
 const [removing,setRemoving]=useState(0);
 const itemsRef=useRef<DraftItem[]>([]);
 const draftRef=useRef<string|null>(null);
 const beginRef=useRef<Promise<string>|null>(null);
 const chainRef=useRef<Promise<unknown>>(Promise.resolve());
 const operations=useRef(new Map<string,Promise<void>>());
 const controllers=useRef(new Map<string,AbortController>());
 const removed=useRef(new Set<string>());
 const mounted=useRef(true);
 const committed=useRef(false);
 const closing=useRef(false);
 const update=useCallback((fn:(items:DraftItem[])=>DraftItem[])=>{
  itemsRef.current=fn(itemsRef.current);
  if(mounted.current)setItems(itemsRef.current);
 },[]);
 const begin=useCallback(async()=>{
  if(draftRef.current)return draftRef.current;
  if(!beginRef.current){
   beginRef.current=gateway<DraftResponse>("task_draft_begin")
    .then(result=>{
     if(!result?.draft_id)throw new Error("Сервер не создал черновик загрузки");
     draftRef.current=result.draft_id;
     return result.draft_id;
    }).catch(error=>{beginRef.current=null;throw error;});
  }
  const pending=beginRef.current;
  if(!pending)throw new Error("Не удалось начать загрузку");
  return await pending;
 },[]);
 const addFiles=useCallback((incoming:File[])=>{
  if(closing.current||committed.current||!incoming.length)return;
  const result=selectPhotoUploadBatch(incoming,itemsRef.current.length,0,MAX_CREATION_PHOTOS);
  if(result.invalidCount)toast.warning("Допустимы только JPG, PNG, WebP и GIF до 15 МБ");
  if(result.excessCount)toast.warning(`Не более ${MAX_CREATION_PHOTOS} фотографий при создании заявки`);
  if(!result.accepted.length)return;
  const entries=result.accepted.map(file=>{
   const id=crypto.randomUUID();
   const controller=new AbortController();
   controllers.current.set(id,controller);
   return {
    id,kind:"manager_reference" as const,file,name:file.name,size:file.size,
    stage:"queued" as const,progress:0,
    preview:URL.createObjectURL(file),
   };
  });
  update(current=>[...current,...entries]);
  for(const entry of entries){
   const controller=controllers.current.get(entry.id)!;
   const promise=chainRef.current.then(async()=>{
    if(removed.current.has(entry.id)||controller.signal.aborted||closing.current)return;
    const draftId=await begin();
    if(removed.current.has(entry.id)||controller.signal.aborted||closing.current)return;
    update(current=>current.map(item=>item.id===entry.id
     ?{...item,stage:"upload",progress:0}:item));
    const storedFile=await optimizeImageForStorage(entry.file,"manager_reference",controller.signal);
    await uploadCreationDraftImage(draftId,entry.id,storedFile,progress=>{
     if(removed.current.has(entry.id))return;
     update(current=>current.map(item=>item.id===entry.id
      ?{...item,stage:progress>=100?"register":"upload",progress}:item));
    },controller.signal);
    if(removed.current.has(entry.id)||closing.current)return;
    update(current=>current.map(item=>item.id===entry.id
     ?{...item,stage:"done",progress:100}:item));
   }).catch(error=>{
    if(removed.current.has(entry.id)||closing.current)return;
    update(current=>current.map(item=>item.id===entry.id
     ?{...item,stage:"error",error:failure(error)}:item));
   });
   const settled=promise.then(()=>undefined);
   operations.current.set(entry.id,settled);
   chainRef.current=settled;
   void settled.finally(()=>{operations.current.delete(entry.id);controllers.current.delete(entry.id);});
  }
 },[begin,update]);
 const remove=useCallback(async(id:string)=>{
  const item=itemsRef.current.find(value=>value.id===id);
  if(!item||committed.current||closing.current||removed.current.has(id))return;
  removed.current.add(id);
  controllers.current.get(id)?.abort();
  if(mounted.current)setRemoving(x=>x+1);
  try{
   await operations.current.get(id);
   const draft=draftRef.current??await beginRef.current?.catch(()=>null);
   if(draft)await gateway("task_draft_remove",{draft_id:draft,file_id:id});
   update(current=>current.filter(value=>value.id!==id));
   if(item.preview)URL.revokeObjectURL(item.preview);
  }catch(error){
   removed.current.delete(id);
   update(current=>current.map(value=>value.id===id?{
    ...value,stage:"error",error:"Не удалось удалить файл: "+failure(error),
   }:value));
   throw error;
  }finally{
   if(mounted.current)setRemoving(x=>Math.max(0,x-1));
  }
 },[update]);
 const retry=useCallback(async(id:string)=>{
  const item=itemsRef.current.find(value=>value.id===id);
  if(!item||item.stage!=="error")return;
  await remove(id);
  addFiles([item.file]);
 },[remove,addFiles]);
 const release=useCallback(()=>{
  for(const entry of itemsRef.current){
   if(entry.preview)URL.revokeObjectURL(entry.preview);
  }
  itemsRef.current=[];
  if(mounted.current)setItems([]);
  draftRef.current=null;
  beginRef.current=null;
  chainRef.current=Promise.resolve();
  operations.current.clear();
  controllers.current.clear();
  removed.current.clear();
 },[]);
 const discard=useCallback(async()=>{
  if(closing.current||committed.current)return;
  closing.current=true;
  for(const [id,controller] of controllers.current){
   removed.current.add(id);
   controller.abort();
  }
  try{
   const draft=draftRef.current??await beginRef.current?.catch(()=>null);
   await Promise.allSettled([...operations.current.values()]);
   if(draft)await gateway("task_draft_cancel",{draft_id:draft});
   release();
  }finally{closing.current=false;}
 },[release]);
 const commit=useCallback(()=>{
  // Called only after the database committed the task and its photos.
  committed.current=true;
  release();
  // The dialog remains mounted between openings; a new creation must be able
  // to start a new draft without carrying over the previous committed flag.
  committed.current=false;
 },[release]);
 useEffect(()=>{
  mounted.current=true;
  // These collections are stable ref objects; their contents remain live until cleanup.
  const activeControllers=controllers.current;
  const removedIds=removed.current;
  const activeOperations=operations.current;
  return ()=>{
   mounted.current=false;
   if(committed.current)return;
   for(const [id,controller] of activeControllers){
    removedIds.add(id);controller.abort();
   }
   const draftRequest=beginRef.current;
   const currentDraft=draftRef.current;
   const active=[...activeOperations.values()];
   for(const item of itemsRef.current)if(item.preview)URL.revokeObjectURL(item.preview);
   void (async()=>{
    try{
     const draft=currentDraft??await draftRequest?.catch(()=>null);
     await Promise.allSettled(active);
     if(draft)await gateway("task_draft_cancel",{draft_id:draft});
    }catch(error){console.error("Could not clean up abandoned creation draft",error);}
   })();
  };
 },[]);
 return {
  items,addFiles,remove,retry,discard,commit,
  getDraftId:()=>draftRef.current,
  canSubmit:items.length>0 && removing===0 &&
   items.every(item=>item.stage==="done") && !!draftRef.current,
  uploading:items.some(item=>item.stage!=="done"&&item.stage!=="error")||removing>0,
  hasFailures:items.some(item=>item.stage==="error"),
 };
}
