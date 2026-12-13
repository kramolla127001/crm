import {useEffect,useRef,useState} from "react";
import {useQuery,useQueryClient} from "@tanstack/react-query";
import {ArrowLeft,ChevronRight,Folder,FolderOpen,FolderPlus,Grid2X2,HardDrive,Image,List,LoaderCircle,RefreshCw,Search,Upload} from "lucide-react";
import {Button} from "@/components/ui/button";
import {Input} from "@/components/ui/input";
import {Dialog,DialogContent,DialogDescription,DialogHeader,DialogTitle} from "@/components/ui/dialog";
import {createStylistStorageFolder,fetchStylistStorage,uploadStylistStorageFile,type StylistLibraryFile} from "@/lib/api";
import {validateStylistStorageFolderName,validateStylistStorageImage} from "@/lib/stylist-storage-write";
import {toast} from "@/lib/toast";
import {cn} from "@/lib/utils";
import {LocalApiError,currentLocalSession,assertLocalSession,captureLocalAccessEpoch,assertLocalAccessEpoch} from "@/lib/local-client";

const PAGE_SIZE=100;
const storageKey=["stylist-storage","page"] as const;
function formatSize(bytes:number):string {
 if(bytes>=1024*1024)return (bytes/1024/1024).toLocaleString("ru-RU",{maximumFractionDigits:1})+" МБ";
 if(bytes<=0)return "0 КБ";
 return Math.ceil(bytes/1024).toLocaleString("ru-RU")+" КБ";
}
function formatDate(raw:string|null):string {
 if(!raw)return "—";
 const date=new Date(raw);
 return Number.isFinite(date.getTime())?date.toLocaleDateString("ru-RU"):"—";
}
function Thumbnail({file,large=false}:{file:StylistLibraryFile;large?:boolean}) {
 const [failed,setFailed]=useState(false);
 useEffect(()=>setFailed(false),[file.path,file.preview_url]);
 if(!file.preview_url||failed)return <span role="status" className="flex h-full w-full items-center justify-center p-2 text-center text-xs text-muted-foreground">
  Изображение недоступно
 </span>;
 return <img src={file.preview_url} alt={large?file.name:""} loading="lazy"
  onError={()=>setFailed(true)}
  className={large?"max-h-[66dvh] max-w-full rounded object-contain":"h-full w-full object-cover"}/>;
}

/** Permission-aware, full-page explorer of the private stylist-library Storage bucket.
 * Folder names use their Russian SQL labels; immutable Storage keys drive navigation.
 */
export function StorageBrowser({canManage=false,userId=""}:{canManage?:boolean;userId?:string}) {
 const qc=useQueryClient();
 const [folder,setFolder]=useState("");
 const [offset,setOffset]=useState(0);
 const [searchInput,setSearchInput]=useState("");
 const [search,setSearch]=useState("");
 const [view,setView]=useState<"list"|"grid">("grid");
 const [previewPath,setPreviewPath]=useState<string|null>(null);
 const filePicker=useRef<HTMLInputElement>(null);
 const [folderDialog,setFolderDialog]=useState(false);
 const [folderName,setFolderName]=useState("");
 const [creating,setCreating]=useState(false);
 const [uploading,setUploading]=useState(false);
 const [uploadStatus,setUploadStatus]=useState("");
 useEffect(()=>{
  const id=setTimeout(()=>{setSearch(searchInput.trim());setOffset(0)},250);
  return ()=>clearTimeout(id);
 },[searchInput]);
 const root=useQuery({
  queryKey:[...storageKey,userId,"",0,""],
  queryFn:()=>fetchStylistStorage("",0,""),
  staleTime:0,gcTime:0,retry:false,refetchOnMount:"always",refetchOnWindowFocus:true,refetchOnReconnect:true,refetchInterval:90_000,
 });
 const page=useQuery({
  queryKey:[...storageKey,userId,folder,offset,search],
  queryFn:()=>fetchStylistStorage(folder,offset,search),
  staleTime:0,gcTime:0,retry:false,refetchOnMount:"always",refetchOnWindowFocus:true,refetchOnReconnect:true,refetchInterval:90_000,
 });
 const data=page.isError||page.isFetching?undefined:page.data;
 const rootFolders=root.isError||root.isFetching?[]:root.data?.folders??[];
 const managementAllowed=canManage&&data?.can_manage===true;
 const preview=data?.files.find(file=>file.path===previewPath)??null;
 useEffect(()=>{if(page.isError){setPreviewPath(null);setFolderDialog(false);}},[page.isError]);
 useEffect(()=>{if(!canManage||data?.can_manage===false)setFolderDialog(false);},[canManage,data?.can_manage]);
 const labels=new Map((data?.breadcrumbs??[]).map(item=>[item.path,item.name]));
 const parts=folder.split("/").filter(Boolean);
 const breadcrumbs=[{path:"",name:"Все папки"},...parts.map((part,index)=>{
  const path=parts.slice(0,index+1).join("/");
  return {path,name:labels.get(path)??part};
 })];
 function goTo(path:string) {
  setFolder(path);
  setOffset(0);setSearchInput("");setSearch("");
  setPreviewPath(null);
 }
 async function createFolder() {
  if(!managementAllowed||creating||uploading)return;
  const name=folderName.trim();
  const invalid=validateStylistStorageFolderName(name);
  if(invalid){toast.error(invalid);return;}
  setCreating(true);
  try{
   const result=await createStylistStorageFolder(folder,name);
   await qc.invalidateQueries({queryKey:["stylist-storage"]});
   setFolderDialog(false);setFolderName("");
   goTo(result.path);
   toast.success("Папка создана");
  }catch(error){
   toast.error(error instanceof Error?error.message:"Не удалось создать папку");
  }finally{setCreating(false);}
 }
 async function uploadFiles(files:File[]) {
  if(!managementAllowed||uploading||creating||files.length===0)return;
  if(files.length>20){toast.error("Можно загрузить не более 20 фотографий за раз");return;}
  for(const file of files){
   const error=validateStylistStorageImage(file);
   if(error){toast.error(file.name+": "+error);return;}
  }
  const initiatedSession=currentLocalSession();
  if(!initiatedSession||initiatedSession.id!==userId){toast.error("Сессия изменилась. Войдите заново.");return;}
  const initiatedEpoch=captureLocalAccessEpoch();
  setUploading(true);
  const currentFolder=folder;
  let succeeded=0;
  const failures:string[]=[];
  let interrupted=false;
  try{
   for(const [index,file] of files.entries()){
    setUploadStatus("Загрузка "+(index+1)+"/"+files.length+": "+file.name);
    try{
     assertLocalSession(initiatedSession);
     assertLocalAccessEpoch(initiatedEpoch);
     await uploadStylistStorageFile(currentFolder,file);
     assertLocalAccessEpoch(initiatedEpoch);
     succeeded++;
    }catch(error){
     failures.push(file.name+": "+(error instanceof Error?error.message:"Ошибка загрузки"));
     if(error instanceof LocalApiError&&(error.status===401||error.status===403||error.code==="CRM_SESSION_CHANGED"||error.code==="CRM_ACCESS_CHANGED")){interrupted=true;break;}
    }
   }
   if(interrupted){
    // Do not repopulate another session/access epoch with stale folder data.
    if(currentLocalSession()?.token===initiatedSession.token){
     toast.error("Загрузка остановлена: доступ изменился. Обновите папку; часть файлов могла сохраниться.");
    }
    return;
   }
   if(succeeded){
    setSearchInput("");setSearch("");setOffset(0);
    await qc.invalidateQueries({queryKey:["stylist-storage"]});
    toast.success("Загружено фотографий: "+succeeded);
   }
   if(failures.length)toast.error("Не удалось загрузить "+failures.length+" файл(ов): "+failures.slice(0,2).join("; "));
  }finally{setUploading(false);setUploadStatus("");}
 }
 const activeRoot=(path:string)=>folder===path||folder.startsWith(path+"/");
 const hasContent=!!data&&(data.folders.length>0||data.files.length>0);
 return <div className="flex min-h-0 min-w-0 flex-1 overflow-hidden rounded-xl border bg-card">
  <aside aria-label="Папки хранилища" className="hidden w-56 shrink-0 flex-col gap-1 overflow-y-auto border-r bg-muted/20 p-3 md:flex">
   <div className="mb-2 flex items-center gap-2 px-2 text-xs font-semibold uppercase tracking-wide text-muted-foreground">
    <HardDrive className="size-4"/> stylist-library
   </div>
   <button type="button" onClick={()=>goTo("")}
    className={cn("flex min-h-9 items-center gap-2 rounded-md px-2 text-left text-sm hover:bg-muted",
     folder===""&&"bg-primary/10 font-semibold text-primary")}>
    <FolderOpen className="size-4 shrink-0"/> Все папки
   </button>
   {root.isPending&&<span className="px-2 py-3 text-xs text-muted-foreground">Загрузка папок…</span>}
   {root.isError&&<button type="button" className="px-2 py-3 text-left text-xs text-destructive" onClick={()=>void root.refetch()}>
    Не удалось загрузить список папок. Повторить
   </button>}
   {rootFolders.map(item=><button type="button" key={item.path} onClick={()=>goTo(item.path)}
    title={item.name} className={cn("flex min-h-9 items-center gap-2 rounded-md px-2 text-left text-sm hover:bg-muted",
     activeRoot(item.path)&&"bg-primary/10 font-medium text-primary")}>
    <Folder className="size-4 shrink-0 text-primary"/>
    <span className="truncate">{item.name}</span>
   </button>)}
  </aside>
  <section className="flex min-h-0 min-w-0 flex-1 flex-col">
   {managementAllowed&&<input ref={filePicker} type="file" multiple
    accept="image/jpeg,image/png,image/webp,image/gif" className="sr-only"
    aria-label="Выбрать фотографии для загрузки"
    onChange={event=>{
     const selected=Array.from(event.currentTarget.files??[]);
     event.currentTarget.value="";
     void uploadFiles(selected);
    }}/>}
   <div className="flex shrink-0 flex-wrap items-center justify-between gap-3 border-b p-3">
    <nav aria-label="Путь к папке" className="flex min-w-0 flex-wrap items-center gap-1 text-sm">
     {folder!==""&&<button type="button" aria-label="На уровень выше" title="На уровень выше"
      onClick={()=>goTo(parts.slice(0,-1).join("/"))} className="rounded-md p-1.5 hover:bg-muted">
      <ArrowLeft className="size-4"/>
     </button>}
     {breadcrumbs.map((item,index)=><span key={item.path} className="flex min-w-0 items-center gap-1">
      {index>0&&<ChevronRight className="size-3.5 shrink-0 text-muted-foreground"/>}
      <button type="button" onClick={()=>goTo(item.path)}
       aria-current={index===breadcrumbs.length-1?"location":undefined}
       className={cn("max-w-40 truncate rounded px-1.5 py-1 hover:bg-muted",
        index===breadcrumbs.length-1?"font-medium":"text-muted-foreground")}>
       {item.name}
      </button>
     </span>)}
    </nav>
    <div className="flex min-w-0 flex-1 flex-wrap items-center justify-end gap-2">
     {managementAllowed&&<>
      <Button type="button" variant="outline" size="sm" disabled={creating||uploading}
       onClick={()=>setFolderDialog(true)}>
       <FolderPlus className="size-4"/> Создать папку
      </Button>
      <Button type="button" size="sm" disabled={uploading||creating}
       onClick={()=>filePicker.current?.click()}>
       {uploading?<LoaderCircle className="size-4 animate-spin"/>:<Upload className="size-4"/>}
       Загрузить файлы
      </Button>
     </>}
     <div className="relative w-full sm:w-52">
      <Search className="pointer-events-none absolute left-2.5 top-2.5 size-4 text-muted-foreground"/>
      <Input aria-label="Поиск в текущей папке" value={searchInput} onChange={event=>setSearchInput(event.target.value)}
       placeholder="Поиск в папке…" className="h-9 pl-9 text-sm"/>
     </div>
     <Button variant="outline" size="icon" title="Обновить" aria-label="Обновить содержимое"
      onClick={()=>void qc.invalidateQueries({queryKey:["stylist-storage"]})}>
      <RefreshCw className="size-4"/>
     </Button>
     <Button variant={view==="list"?"secondary":"outline"} size="icon" title="Список"
      aria-label="Список" aria-pressed={view==="list"} onClick={()=>setView("list")}><List className="size-4"/></Button>
     <Button variant={view==="grid"?"secondary":"outline"} size="icon" title="Плитка"
      aria-label="Плитка" aria-pressed={view==="grid"} onClick={()=>setView("grid")}><Grid2X2 className="size-4"/></Button>
    </div>
   </div>
   <div className={cn("min-h-0 flex-1 overflow-auto p-3 sm:p-4",managementAllowed&&"relative")}
    onDragOver={managementAllowed?event=>{if(event.dataTransfer.types.includes("Files"))event.preventDefault()}:undefined}
    onDrop={managementAllowed?event=>{
     if(!event.dataTransfer.files.length)return;
     event.preventDefault();
     void uploadFiles(Array.from(event.dataTransfer.files));
    }:undefined}>
    {managementAllowed&&<p className="mb-3 text-xs text-muted-foreground">
     Перетащите фотографии в эту область или используйте «Загрузить файлы». JPEG, PNG, WebP, GIF · до 15 МБ.
    </p>}
    {uploading&&<p role="status" className="mb-3 flex items-center gap-2 text-sm text-primary">
     <LoaderCircle className="size-4 animate-spin"/>{uploadStatus}
    </p>}
    {page.isPending||page.isFetching?<div className="flex items-center justify-center gap-2 py-12 text-sm text-muted-foreground">
     <LoaderCircle className="size-4 animate-spin"/> Загружаем содержимое папки…
    </div>:page.isError?<div role="alert" className="flex flex-col items-center gap-3 py-12 text-sm text-destructive">
     {page.error instanceof Error?page.error.message:"Не удалось открыть папку"}
     <Button size="sm" variant="outline" onClick={()=>void page.refetch()}>Повторить</Button>
    </div>:!hasContent?<p className="py-12 text-center text-sm text-muted-foreground">
     {search?"В этой папке ничего не найдено.":"Эта папка пуста."}
    </p>:view==="grid"?<div className="grid grid-cols-2 gap-3 sm:grid-cols-3 lg:grid-cols-4 2xl:grid-cols-5">
     {data?.folders.map(item=><button key={item.path} type="button" onClick={()=>goTo(item.path)}
      title={item.name} className="flex min-w-0 flex-col items-center gap-3 rounded-lg border bg-muted/20 p-5 text-sm hover:bg-muted/40">
      <Folder className="size-12 text-primary"/>
      <span className="w-full truncate text-center font-medium">{item.name}</span>
     </button>)}
     {data?.files.map(file=><button key={file.path} type="button" onClick={()=>setPreviewPath(file.path)}
      aria-label={"Открыть фото "+file.name} className="group min-w-0 rounded-lg border bg-background p-2 text-left hover:border-primary/50">
      <span className="block aspect-[4/3] overflow-hidden rounded-md bg-muted/30"><Thumbnail file={file}/></span>
      <span className="mt-2 block truncate text-xs font-medium" title={file.name}>{file.name}</span>
      <span className="mt-1 block text-xs text-muted-foreground">{formatSize(file.size)}</span>
     </button>)}
    </div>:<div className="min-w-[370px]">
     <div className="grid grid-cols-[minmax(0,1fr)_7rem_5rem] gap-3 border-b px-2 pb-2 text-xs text-muted-foreground">
      <span>Имя</span><span>Изменено</span><span className="text-right">Размер</span>
     </div>
     {data?.folders.map(item=><button key={item.path} type="button" onClick={()=>goTo(item.path)}
      className="grid min-h-14 w-full grid-cols-[minmax(0,1fr)_7rem_5rem] items-center gap-3 border-b px-2 text-left text-sm hover:bg-muted/30">
      <span className="flex min-w-0 items-center gap-3"><Folder className="size-7 shrink-0 text-primary"/>
       <span className="truncate">{item.name}</span></span>
      <span className="text-xs text-muted-foreground">—</span><span className="text-right text-xs text-muted-foreground">—</span>
     </button>)}
     {data?.files.map(file=><button key={file.path} type="button" onClick={()=>setPreviewPath(file.path)}
      aria-label={"Открыть фото "+file.name}
      className="grid min-h-14 w-full grid-cols-[minmax(0,1fr)_7rem_5rem] items-center gap-3 border-b px-2 text-left text-sm hover:bg-muted/30">
      <span className="flex min-w-0 items-center gap-3">
       <span className="block size-10 shrink-0 overflow-hidden rounded bg-muted/30"><Thumbnail file={file}/></span>
       <span className="min-w-0 truncate">{file.name}</span>
      </span>
      <span className="text-xs text-muted-foreground">{formatDate(file.updated_at)}</span>
      <span className="text-right text-xs text-muted-foreground">{formatSize(file.size)}</span>
     </button>)}
    </div>}
   </div>
   <footer className="flex shrink-0 flex-wrap items-center justify-between gap-2 border-t px-4 py-2 text-xs text-muted-foreground">
    <span>{data?"Файлов на странице: "+data.files.length+" · Папок: "+data.folders.length:"Приватная библиотека"}</span>
    {(offset>0||data?.has_more)&&<div className="flex items-center gap-2">
     <Button size="sm" variant="outline" disabled={offset===0} onClick={()=>setOffset(n=>Math.max(0,n-PAGE_SIZE))}>Назад</Button>
     <span>Страница {Math.floor(offset/PAGE_SIZE)+1}</span>
     <Button size="sm" variant="outline" disabled={!data?.has_more} onClick={()=>setOffset(n=>n+PAGE_SIZE)}>Далее</Button>
    </div>}
   </footer>
  </section>
  {managementAllowed&&<Dialog open={folderDialog} onOpenChange={open=>{if(!creating)setFolderDialog(open)}}>
   <DialogContent>
    <DialogHeader>
     <DialogTitle>Новая папка</DialogTitle>
     <DialogDescription>
      Папка будет создана внутри {folder?breadcrumbs.at(-1)?.name:"корня библиотеки"}.
      Её можно будет открыть сразу, даже если она пока пуста.
     </DialogDescription>
    </DialogHeader>
    <form className="space-y-4" onSubmit={event=>{event.preventDefault();void createFolder()}}>
     <label htmlFor="storage-folder-name" className="block text-sm font-medium">Название папки</label>
     <Input id="storage-folder-name" autoFocus maxLength={100}
      value={folderName} onChange={event=>setFolderName(event.target.value)}
      placeholder="Например, Новая коллекция" disabled={creating}/>
     <div className="flex justify-end gap-2">
      <Button type="button" variant="outline" disabled={creating}
       onClick={()=>setFolderDialog(false)}>Отмена</Button>
      <Button type="submit" disabled={creating||!folderName.trim()}>
       {creating&&<LoaderCircle className="size-4 animate-spin"/>} Создать
      </Button>
     </div>
    </form>
   </DialogContent>
  </Dialog>}
  <Dialog open={preview!==null} onOpenChange={open=>{if(!open)setPreviewPath(null)}}>
   <DialogContent className="max-h-[90dvh] max-w-5xl overflow-y-auto">
    <DialogHeader>
     <DialogTitle className="pr-7 break-words">{preview?.name??"Фотография"}</DialogTitle>
     <DialogDescription className="break-all">
      {preview?.path??""} {preview?"· "+formatSize(preview.size)+" · "+formatDate(preview.updated_at):""}
     </DialogDescription>
    </DialogHeader>
    <div className="flex min-h-44 items-center justify-center rounded-lg bg-muted/30 p-3">
     {preview?<Thumbnail file={preview} large/>:<Image className="size-8 text-muted-foreground"/>}
    </div>
   </DialogContent>
  </Dialog>
 </div>;
}
