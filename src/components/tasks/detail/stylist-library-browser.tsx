import {useEffect,useMemo,useRef,useState} from "react";
import {useQueryClient} from "@tanstack/react-query";
import {ArrowLeft,Check,ChevronRight,Folder,Grid2X2,
 List,LoaderCircle,Maximize2,RefreshCw,Search,X} from "lucide-react";
import {Button} from "@/components/ui/button";
import {Input} from "@/components/ui/input";
import {PHOTO_DETAIL_GRID_CLASS} from "@/components/tasks/upload";
import {cn} from "@/lib/utils";
import {toast} from "@/lib/toast";
import {attachStylistLibraryPhotos,fetchStylistLibrary,qk,
 type StylistLibraryFile,type StylistLibraryPage} from "@/lib/api";

const PAGE_SIZE=100;

/** Missing or expired source images retain their card instead of vanishing. */
function LibraryThumbnail({file,layout}:{file:StylistLibraryFile;layout:"grid"|"list"}){
 const [failed,setFailed]=useState(false);
 useEffect(()=>setFailed(false),[file.path,file.preview_url]);
 if(!file.preview_url||failed)
  return <span role="status" aria-label="Ошибка загрузки фотографии" className={cn(
   "flex items-center justify-center text-center text-[10px] leading-tight text-muted-foreground",
   layout==="grid"?"h-full w-full px-2":"min-h-9 w-24 shrink-0 px-1")}>
   Ошибка загрузки фотографии
  </span>;
 return <img src={file.preview_url} alt={layout==="grid"?file.name:""}
  loading="lazy" onError={()=>setFailed(true)}
  className={layout==="grid"?"h-full w-full object-cover":"size-9 shrink-0 rounded object-cover"}/>;
}
function formatSize(bytes:number) {
 if(bytes>=1024*1024)return (bytes/1024/1024).toLocaleString("ru-RU",{maximumFractionDigits:1})+" МБ";
 return Math.max(1,Math.ceil(bytes/1024))+" КБ";
}
function formatDate(iso:string|null) {
 if(!iso)return "—";
 const date=new Date(iso);
 return Number.isFinite(date.valueOf())?date.toLocaleDateString("ru-RU"):"—";
}
function crumbs(folder:string,labels?:readonly {path:string;name:string}[]) {
 const names=new Map((labels??[]).map(item=>[item.path,item.name]));
 const parts=folder.split("/").filter(Boolean);
 return [{title:"Библиотека",path:""},...parts.map((name,index)=>{
  const path=parts.slice(0,index+1).join("/");
  return {title:names.get(path)??name,path};
 })];
}
export function StylistLibraryBrowser({taskId,remaining,onBusyChange}:{
 taskId:string;remaining:number;onBusyChange?:(busy:boolean)=>void;
}) {
 const qc=useQueryClient();
 const [folder,setFolder]=useState("");
 const initialFolderChecked=useRef(false);
 const [searchInput,setSearchInput]=useState("");
 const [search,setSearch]=useState("");
 const [offset,setOffset]=useState(0);
 const [refresh,setRefresh]=useState(0);
 const [view,setView]=useState<"list"|"grid">("list");
 const [page,setPage]=useState<StylistLibraryPage|null>(null);
 const [loading,setLoading]=useState(true);
 const [error,setError]=useState<string|null>(null);
 const [selected,setSelected]=useState<Record<string,StylistLibraryFile>>({});
 const [busy,setBusy]=useState(false);
 const [preview,setPreview]=useState<StylistLibraryFile|null>(null);
 const selectedFiles=useMemo(()=>Object.values(selected),[selected]);
 const count=selectedFiles.length;

 useEffect(()=>{
  const id=setTimeout(()=>{
   setSearch(searchInput.trim());
   setOffset(0);
  },240);
  return ()=>clearTimeout(id);
 },[searchInput]);
 useEffect(()=>{
  let mounted=true;
  setLoading(true);setError(null);
  void fetchStylistLibrary(taskId,folder,offset,search)
   .then(data=>{
    if(!mounted)return;
    if(!initialFolderChecked.current&&folder===""&&offset===0&&search===""){
     initialFolderChecked.current=true;
     const suggested=data.suggested_folder;
     if(suggested&&data.folders.some(entry=>entry.path===suggested)){
      setFolder(suggested);
      return; // Keep loader visible until the selected folder loads.
     }
    }
    setPage(data);setLoading(false);
   })
   .catch(err=>{if(mounted){setError(err instanceof Error?err.message:"Не удалось загрузить библиотеку");setLoading(false);}});
  return ()=>{mounted=false};
 },[taskId,folder,offset,search,refresh]);
 const goTo=(path:string)=>{
  setFolder(path);setOffset(0);setSearchInput("");setSearch("");setPreview(null);
 };
 const toggle=(file:StylistLibraryFile)=>{
  setSelected(previous=>{
   if(previous[file.path]){
    const next={...previous};delete next[file.path];return next;
   }
   if(Object.keys(previous).length>=remaining){
    toast.warning(remaining>0?"В галерее достигнут лимит в 20 фотографий":"В галерее уже 20 фотографий");
    return previous;
   }
   return {...previous,[file.path]:file};
  });
 };
 const attach=async()=>{
  if(busy||count===0||count>remaining)return;
  setBusy(true);onBusyChange?.(true);
  try {
   const result=await attachStylistLibraryPhotos(taskId,selectedFiles.map(f=>f.path));
   if(result.added.length){
    const added=new Set(result.added);
    setSelected(prev=>Object.fromEntries(Object.entries(prev).filter(([key])=>!added.has(key))));
    await Promise.all([
     qc.invalidateQueries({queryKey:qk.taskPart(taskId,"slots")}),
     qc.invalidateQueries({queryKey:qk.taskPart(taskId,"activity")}),
     qc.invalidateQueries({queryKey:qk.task(taskId)}),
     qc.invalidateQueries({queryKey:qk.tasks}),
    ]);
    toast.success(`Добавлено фотографий: ${result.added.length}`);
   }
   if(result.failures.length)toast.error(result.failures[0]!.message);
  }catch(err){
   toast.error(err instanceof Error?err.message:"Не удалось добавить фотографии");
  }finally{setBusy(false);onBusyChange?.(false);}
 };
 const files=page?.files??[];
 const folders=page?.folders??[];
 const nothing=!loading&&!error&&files.length===0&&folders.length===0;
 const viewButton=(type:"list"|"grid",label:string,Icon:typeof List)=>
  <button type="button" onClick={()=>setView(type)} title={label} aria-label={label}
   aria-pressed={view===type}
   className={cn("rounded-md border p-2 transition-colors",
     view===type?"border-primary bg-primary/15 text-primary":"border-border bg-card text-muted-foreground hover:text-foreground")}>
   <Icon className="size-4"/>
  </button>;
 const fileItem=(file:StylistLibraryFile)=>{
  const checked=!!selected[file.path];
  if(view==="grid")return <article key={file.path}
   data-testid="stylist-library-photo-card"
   data-selected={checked}
   className={cn(
    "group min-w-0 overflow-hidden rounded-2xl border bg-card p-2.5 shadow-sm transition-[border-color,box-shadow]",
    checked?"border-primary ring-2 ring-primary/60":"border-border/80"
   )}>
   <div className="relative aspect-[3/2] overflow-hidden rounded-xl bg-muted/30">
    <button type="button" aria-pressed={checked}
     aria-label={checked?`Снять выбор ${file.name}`:`Выбрать ${file.name}`}
     title={checked?"Снять выбор фотографии":"Выбрать фотографию для добавления"}
     onClick={()=>toggle(file)} disabled={busy}
     className="relative block h-full w-full overflow-hidden text-left outline-none focus-visible:ring-2 focus-visible:ring-inset focus-visible:ring-ring">
     <LibraryThumbnail file={file} layout="grid"/>
    </button>
    <button type="button" title="Открыть фотографию"
     aria-label={`Просмотреть фото ${file.name}`}
     disabled={!file.preview_url}
     onClick={()=>setPreview(file)}
     className="absolute right-2 top-2 z-10 flex size-6 items-center justify-center rounded-md border border-media-foreground/15 bg-media-overlay text-media-foreground shadow-sm hover:bg-media-overlay-hover focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-primary disabled:opacity-50">
     <Maximize2 className="size-3.5" aria-hidden="true"/>
    </button>
   </div>
   <div className="mt-2 flex min-h-8 items-center justify-between gap-2">
    <span className="min-w-0 truncate text-xs font-medium text-foreground"
     title={file.storage_name&&file.storage_name!==file.name?"В Storage: "+file.storage_name:file.name}>
     {file.name}
    </span>
    <span className="shrink-0 text-[11px] text-muted-foreground">{formatSize(file.size)}</span>
   </div>
  </article>;
  return <div key={file.path}
   className={cn("grid min-h-12 grid-cols-[minmax(0,1fr)_5.5rem_4rem] items-center gap-3 border-b border-border/60 px-2 hover:bg-muted/40",
    checked&&"bg-primary/10")}>
   <button type="button" onClick={()=>toggle(file)} disabled={busy}
    aria-pressed={checked} aria-label={checked?`Снять выбор ${file.name}`:`Выбрать ${file.name}`} className="flex min-w-0 items-center gap-3 text-left text-sm">
    <span className={cn("flex size-5 shrink-0 items-center justify-center rounded border",
     checked?"border-primary bg-primary text-primary-foreground":"border-border")}>
     {checked&&<Check className="size-3.5"/>}
    </span>
    <LibraryThumbnail file={file} layout="list"/>
    <span className="min-w-0 truncate text-foreground" title={file.storage_name&&file.storage_name!==file.name?"В Storage: "+file.storage_name:file.name}>{file.name}</span>
   </button>
   <span className="text-[11px] text-muted-foreground">{formatDate(file.updated_at)}</span>
   <span className="text-right text-[11px] text-muted-foreground">{formatSize(file.size)}</span>
  </div>;
 };
 return <div className="min-w-0 space-y-3" aria-label="Файловый менеджер Supabase">
  <div className="flex flex-wrap items-center justify-between gap-2 border-b border-border pb-3">
   <div className="flex min-w-0 flex-wrap items-center gap-1 text-xs">
    {folder&&<button type="button" aria-label="Назад" title="Назад" onClick={()=>
      goTo(folder.split("/").slice(0,-1).join("/"))} className="mr-1 rounded-md p-1 hover:bg-muted">
     <ArrowLeft className="size-4"/>
    </button>}
    {crumbs(folder,page?.folder===folder?page.breadcrumbs:undefined)
     .map((crumb,index)=><span key={crumb.path} className="inline-flex items-center gap-1">
     {index>0&&<ChevronRight className="size-3.5 text-muted-foreground"/>}
     <button type="button" onClick={()=>goTo(crumb.path)}
      className={cn("max-w-36 truncate rounded px-1.5 py-1 hover:bg-muted",
       index===folder.split("/").filter(Boolean).length?"font-semibold text-foreground":"text-muted-foreground")}>
      {crumb.title}
     </button>
    </span>)}
   </div>
   <div className="flex flex-1 flex-wrap items-center justify-end gap-2">
    <div className="relative min-w-40 flex-1 sm:max-w-64">
     <Search className="pointer-events-none absolute left-2.5 top-2.5 size-4 text-muted-foreground"/>
     <Input aria-label="Поиск по библиотеке" value={searchInput}
      onChange={e=>setSearchInput(e.target.value)}
      placeholder="Поиск в папке..." className="h-9 pl-9 text-xs"/>
    </div>
    <button type="button" aria-label="Обновить папку" title="Обновить папку" onClick={()=>setRefresh(n=>n+1)}
     className="rounded-md border border-border p-2 hover:bg-muted"><RefreshCw className="size-4"/></button>
    {viewButton("list","Список",List)}
    {viewButton("grid","Плитка",Grid2X2)}
   </div>
  </div>
  <div className="min-h-28">
   {loading?<div className="flex items-center justify-center gap-2 py-10 text-sm text-muted-foreground">
    <LoaderCircle className="size-4 animate-spin"/>Загружаем библиотеку…
   </div>:error?<div className="flex items-center justify-center gap-3 py-10 text-sm text-destructive">
    {error}<Button type="button" size="sm" variant="outline" onClick={()=>setRefresh(n=>n+1)}>Повторить</Button>
   </div>:nothing?<p className="py-10 text-center text-xs text-muted-foreground">
    {search?"Ничего не найдено.":"В этой папке пока нет фотографий. Добавьте изображения в библиотеку через администратора."}
   </p>:<>
    {view==="list"&&<div className="grid grid-cols-[minmax(0,1fr)_5.5rem_4rem] gap-3 border-b border-border px-2 pb-1 text-[11px] text-muted-foreground">
     <span>Название</span><span>Изменено</span><span className="text-right">Размер</span>
    </div>}
    <div className={view==="grid"?PHOTO_DETAIL_GRID_CLASS:"space-y-0"}>
     {folders.map(dir=>view==="grid"
      ?<button type="button" key={dir.path} aria-label={dir.name} onClick={()=>goTo(dir.path)}
        className="flex min-w-0 flex-col items-center gap-2 rounded-lg border border-border bg-muted/20 p-4 hover:bg-muted/40">
        <Folder className="size-9 text-primary"/>
        <span title={dir.storage_name&&dir.storage_name!==dir.name
         ?"Путь в Storage: "+dir.path:dir.name}
         className="w-full truncate text-center text-xs text-foreground">{dir.name}</span>
       </button>
      :<button type="button" key={dir.path} aria-label={dir.name} onClick={()=>goTo(dir.path)}
        className="grid min-h-12 w-full grid-cols-[minmax(0,1fr)_5.5rem_4rem] items-center gap-3 border-b border-border/60 px-2 text-left text-sm hover:bg-muted/40">
        <span className="flex min-w-0 items-center gap-3 text-foreground">
         <Folder className="size-7 shrink-0 text-primary"/>
         <span className="truncate" title={dir.storage_name&&dir.storage_name!==dir.name
           ?"Путь в Storage: "+dir.path:dir.name}>{dir.name}</span>
        </span><span className="text-xs text-muted-foreground">—</span>
        <span className="text-right text-xs text-muted-foreground">—</span>
       </button>)}
     {files.map(fileItem)}
    </div>
   </>}
  </div>
  {!loading&&!error&&(offset>0||page?.has_more)&&
   <div className="flex items-center justify-end gap-2 text-xs">
    <Button type="button" variant="outline" size="sm" disabled={offset===0} onClick={()=>setOffset(n=>Math.max(0,n-PAGE_SIZE))}>Назад</Button>
    <span className="text-muted-foreground">Страница {Math.floor(offset/PAGE_SIZE)+1}</span>
    <Button type="button" variant="outline" size="sm" disabled={!page?.has_more} onClick={()=>setOffset(n=>n+PAGE_SIZE)}>Далее</Button>
   </div>}
  {preview?.preview_url&&<div className="rounded-lg border border-border bg-card p-2">
   <div className="flex items-center justify-between gap-2 pb-2 text-xs">
    <span className="truncate font-medium">{preview.name}</span>
    <button type="button" onClick={()=>setPreview(null)} aria-label="Закрыть просмотр" className="rounded p-1 hover:bg-muted">
     <X className="size-4"/>
    </button>
   </div>
   <img src={preview.preview_url} alt={preview.name}
    className="mx-auto max-h-80 max-w-full rounded object-contain"/>
  </div>}
  <div className="flex flex-wrap items-center justify-between gap-2 border-t border-border pt-3">
   <span className="text-xs text-muted-foreground">
    Выбрано: {count} · Осталось мест: {Math.max(0,remaining)}
   </span>
   <div className="flex items-center gap-2">
    {count>0&&<Button type="button" variant="outline" size="sm" disabled={busy} onClick={()=>setSelected({})}>Очистить выбор</Button>}
    <Button type="button" size="sm" disabled={busy||count===0||count>remaining||remaining<=0}
     onClick={()=>{void attach()}}>
     {busy?<LoaderCircle className="size-4 animate-spin"/>:<Check className="size-4"/>}
     Добавить выбранные ({count})
    </Button>
   </div>
  </div>
 </div>;
}
