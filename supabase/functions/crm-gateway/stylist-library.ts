import type { SupabaseClient } from "npm:@supabase/supabase-js@2.57.4";
import {folderForRussianCategory} from "./stylist-library-category.ts";
import {sanitizeUploadedImage} from "./image-processing.ts";

type Payload = Record<string, unknown>;
type Reply = (body: unknown, status?: number) => Response;
const BUCKET = "stylist-library";
const LIMIT = 100;
const MAX_FILE = 15 * 1024 * 1024;
const UUID = /^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/i;

export function libraryPathIsValid(input: unknown, allowEmpty = false): input is string {
 if (typeof input !== "string" || input.length > 500 ||
     (!allowEmpty && input.length === 0) || input.startsWith("/") ||
     input.endsWith("/") || input.includes("\\") || /[\x00-\x1f\x7f]/.test(input))
  return false;
 return input === "" || input.split("/").every(segment =>
   segment.length > 0 && segment !== "." && segment !== "..");
}
export function libraryFolderNameIsValid(input:unknown):input is string {
 return typeof input==="string" && input.length>=1 && input.length<=100 &&
  input.trim()===input && input!=="." && input!==".." &&
  !input.startsWith(".") && !input.endsWith(".") &&
  !input.includes("/") && !input.includes("\\") && !/[\x00-\x1f\x7f]/.test(input);
}
export function libraryFileNameIsValid(input:unknown):input is string {
 return typeof input==="string"&&input.length>=1&&input.length<=180&&
  input.trim()===input&&!input.startsWith(".")&&
  !input.includes("/")&&!input.includes("\\")&&!/[\x00-\x1f\x7f]/.test(input);
}
function imageMime(name: string): string | null {
 const ext = name.toLowerCase().match(/\.([a-z0-9]+)$/)?.[1];
 switch (ext) {
  case "jpg": case "jpeg": return "image/jpeg";
  case "png": return "image/png";
  case "webp": return "image/webp";
  case "gif": return "image/gif";
  default: return null;
 }
}
type CatalogFile = {
 storage_path:string;original_filename:string;mime_type:string|null;
 size_bytes:number;storage_updated_at:string|null;
};
type StorageEntry = {
 name:string;
 id?:string|null;
 updated_at?:string|null;
 metadata?:Record<string,unknown>|null;
};
function filePath(folder:string,name:string) {
 return folder ? `${folder}/${name}` : name;
}
const errorResult = (reply:Reply,message:string,status=400) =>
 reply({error:message},status);

/** Never expose the service key or Storage list/copy methods to a browser.
 * Each request validates the CRM session and one of two independent permissions:
 * standalone storage.view or the task-and-stage-scoped gallery grant.
 */
export async function handleStylistLibrary(
 admin:SupabaseClient, token:string, op:string, data:Payload, reply:Reply,
):Promise<Response> {
 const isWrite=op==="stylist_storage_mkdir";
 const standalone=op==="stylist_storage_list"||isWrite;
 const taskId=standalone?"":String(data.task_id??"");
 if(!standalone&&!UUID.test(taskId))
  return errorResult(reply,"Некорректная заявка");
 // Standalone browsing uses storage.view; attaching to a task retains the
 // independent task-stage and files.use_stylist_library checks.
 const {data:authorized,error:authError}=standalone
  ?await admin.rpc(isWrite?"local_stylist_storage_manage_access":"local_stylist_storage_access",{p_token:token})
  :await admin.rpc("local_stylist_library_access",{
    p_token:token,p_task_id:taskId,
   });
 if(authError || !authorized?.actor_id)
  return errorResult(reply,
   authError?.code==="28000"?"Сессия истекла":
   standalone?"Нет прав для просмотра хранилища":
   "Библиотека доступна при наличии разрешения и доступа к заявке на этапе «Стилизация: В работе»",
   authError?.code==="28000"?401:403);

 if(isWrite){
  const parent=data.folder??"";
  const name=data.name;
  if(!libraryPathIsValid(parent,true)||!libraryFolderNameIsValid(name))
   return errorResult(reply,"Недопустимое название папки");
  const path=filePath(parent,name);
  if(!libraryPathIsValid(path))
   return errorResult(reply,"Слишком длинный путь папки");
  if(parent){
   const {data:parentRow,error:parentError}=await admin.from("stylist_library_folders")
    .select("storage_path").eq("storage_path",parent).maybeSingle();
   if(parentError||!parentRow)return errorResult(reply,"Родительская папка недоступна",404);
  }
  const {data:existing,error:existingError}=await admin.from("stylist_library_folders")
   .select("storage_path").eq("storage_path",path).maybeSingle();
  if(existingError)return errorResult(reply,"Не удалось проверить название папки",502);
  if(existing)return errorResult(reply,"Папка с таким названием уже существует",409);
  const {data:storageEntries,error:storageError}=await admin.storage.from(BUCKET)
   .list(parent,{search:name,limit:100});
  if(storageError)return errorResult(reply,"Не удалось проверить папку в Storage",502);
  if((storageEntries??[]).some(entry=>entry.name===name))
   return errorResult(reply,"Папка или файл с таким именем уже существует",409);
  const {error:insertError}=await admin.from("stylist_library_folders")
   .insert({storage_path:path,name_ru:name});
  if(insertError)return errorResult(reply,
   insertError.code==="23505"?"Папка уже существует":"Не удалось создать папку",
   insertError.code==="23505"?409:502);
  return reply({data:{ok:true,path,name}});
 }
 if(op==="stylist_library_list"||op==="stylist_storage_list") {
  const folder=data.folder??"";
  const offset=data.offset??0;
  const search=data.search??"";
  if(!libraryPathIsValid(folder,true)||
     (typeof offset!=="number" || !Number.isInteger(offset))||offset<0||offset>20000 ||
     typeof search!=="string"||search.length>100||
     /[\x00-\x1f\x7f]/.test(search))
   return errorResult(reply,"Некорректные параметры каталога");

  // Storage is authoritative for keys; the private SQL catalog is refreshed
  // from its metadata without touching storage.objects or losing Russian labels.
  const {error:syncError}=await admin.rpc("local_stylist_library_sync",{p_folder:folder});
  if(syncError){
   console.error("Stylist library catalog sync failed",syncError.code);
   return errorResult(reply,"Не удалось обновить каталог библиотеки",502);
  }
  let query=admin.from("stylist_library_files")
   .select("storage_path,original_filename,mime_type,size_bytes,storage_updated_at",{count:"exact"})
   .eq("folder_path",folder)
   .gt("size_bytes",0).lte("size_bytes",MAX_FILE)
   .in("mime_type",["image/jpeg","image/png","image/webp","image/gif"])
   .order("original_filename",{ascending:true})
   .order("storage_path",{ascending:true})
   .range(Number(offset),Number(offset)+LIMIT-1);
  if(search)query=query.ilike("original_filename","%"+search.replace(/[%_\\]/g,"\\$&")+"%");
  const {data:catalog,count,error:catalogError}=await query;
  if(catalogError){
   console.error("Stylist library catalog read failed",catalogError.code);
   return errorResult(reply,"Не удалось получить файлы библиотеки",502);
  }

  // Folder hierarchy still comes from Storage, including folders that have
  // not yet been visited/synchronized. Searching is scoped to file labels.
  const {data:entries,error:listError}=offset===0&&!search
   ?await admin.storage.from(BUCKET)
     .list(folder,{limit:1000,offset:0,sortBy:{column:"name",order:"asc"}})
   :{data:[] as StorageEntry[],error:null};
  if(listError){
   console.error("Stylist library folders failed",listError.name);
   return errorResult(reply,"Не удалось открыть папку библиотеки",502);
  }
  const folderEntries=((entries??[]) as StorageEntry[])
   .filter(entry=>entry.id===null&&entry.name!==".emptyFolderPlaceholder");
  // Every Storage path gets an independent, admin-editable Russian display
  // label. Never rename or move physical Storage objects to translate them.
  const visiblePaths=folderEntries.map(entry=>filePath(folder,entry.name));
  if(visiblePaths.length){
   const {error:folderSyncError}=await admin.from("stylist_library_folders")
    .upsert(folderEntries.map(entry=>({
     storage_path:filePath(folder,entry.name),name_ru:entry.name,
    })),{onConflict:"storage_path",ignoreDuplicates:true});
   if(folderSyncError){
    console.error("Stylist folder registry sync failed",folderSyncError.code);
    return errorResult(reply,"Не удалось обновить названия папок",502);
   }
  }
  // Empty folders live in the SQL registry until they receive their first
  // Storage object. Merge them with physical Storage folders for both explorers.
  const {data:registeredFolders,error:registryError}=await admin
   .from("stylist_library_folders").select("storage_path,name_ru")
   .eq("parent_path",folder).order("storage_path",{ascending:true}).limit(1000);
  if(registryError)return errorResult(reply,"Не удалось получить список папок",502);
  const shownEntries=new Map<string,StorageEntry>(folderEntries.map((entry):[string,StorageEntry]=>[
   filePath(folder,entry.name),entry,
  ]));
  for(const row of registeredFolders??[]){
   const path=String(row.storage_path);
   if(!shownEntries.has(path))
    shownEntries.set(path,{name:path.split("/").at(-1)??path,id:null});
  }
  const segments=folder.split("/").filter(Boolean);
  const ancestorPaths=segments.map((_,index)=>segments.slice(0,index+1).join("/"));
  const labelPaths=[...new Set([...shownEntries.keys(),...ancestorPaths])];
  let folderLabels=new Map<string,string>();
  if(labelPaths.length){
   const {data:storedLabels,error:labelError}=await admin
    .from("stylist_library_folders").select("storage_path,name_ru")
    .in("storage_path",labelPaths);
   if(labelError){
    console.error("Stylist folder label lookup failed",labelError.code);
    return errorResult(reply,"Не удалось получить названия папок",502);
   }
   folderLabels=new Map((storedLabels??[]).map(row=>[
    String(row.storage_path),String(row.name_ru),
   ]));
  }
  const folders=[...shownEntries.values()].map(entry=>{
   const path=filePath(folder,entry.name);
   return {type:"folder" as const,
    name:folderLabels.get(path)??entry.name,
    storage_name:entry.name,path};
  });
  const breadcrumbs=ancestorPaths.map(path=>({
   path,name:folderLabels.get(path)??path.split("/").at(-1)??path,
  }));
  // Resolve a suggested root folder using this task's catalog product.
  // Authorization to browse this task was verified at the start of this request.
  let suggestedFolder:string|null=null;
  if(!standalone&&folder===""&&offset===0&&!search&&folders.length){
   const {data:task,error:taskError}=await admin.from("tasks")
    .select("catalog_product_id,ld_article").eq("id",taskId).maybeSingle();
   if(taskError)console.error("Library task lookup failed",taskError.code);
   if(task){
    let categoryRu:string|null=null;
    const chooseRussianName=(value:{category?:unknown;category_ru?:unknown}|null)=>{
     // Imported category is frequently English (Dress, Jeans, ...). It is
     // NOT used for folder matching unless it is itself written in Russian.
     const russian=value?.category_ru;
     if(typeof russian==="string"&&russian.trim())return russian.trim();
     const original=value?.category;
     if(typeof original==="string"&&/[А-Яа-яЁё]/.test(original))
      return original.trim();
     return null;
    };
    if(task.catalog_product_id){
     const {data:product,error:productError}=await admin.from("catalog_products")
      .select("category,category_ru").eq("id",task.catalog_product_id).maybeSingle();
     if(productError)console.error("Library product lookup failed",productError.code);
     categoryRu=chooseRussianName(product);
    }
    if(!categoryRu&&typeof task.ld_article==="string"&&task.ld_article.trim()){
     // Legacy tasks: resolve the product by article, then compare only Russian
     // category and folder labels; the English Storage name is never a match.
     const article=task.ld_article.trim().replace(/[%_\\]/g,"\\$&");
     const {data:product,error:productError}=await admin.from("catalog_products")
      .select("category,category_ru").ilike("article",article).limit(1).maybeSingle();
     if(productError)console.error("Library legacy article lookup failed",productError.code);
     categoryRu=chooseRussianName(product);
    }
    suggestedFolder=folderForRussianCategory(categoryRu,folders);
   }
  }
  const files=((catalog??[]) as CatalogFile[]).filter(file=>
   typeof file.storage_path==="string" &&
   imageMime(file.storage_path)===file.mime_type);
  const paths=files.map(file=>file.storage_path);
  const {data:signed,error:signError}=paths.length
   ?await admin.storage.from(BUCKET).createSignedUrls(paths,600)
   :{data:[],error:null};
  if(signError)console.error("Stylist library preview signs failed",signError.name);
  const urls=new Map<string,string|null>((signed??[]).map((item,index):[string,string|null] =>
   [paths[index]!,!item.error&&typeof item.signedUrl==="string"?item.signedUrl:null]));
  return reply({data:{ok:true,folder,offset,has_more:(count??0)>Number(offset)+LIMIT,
   suggested_folder:suggestedFolder,breadcrumbs,
   folders,
   files:files.map(file=>({
    type:"file",name:file.original_filename,
    storage_name:file.storage_path.split("/").at(-1)??file.storage_path,
    path:file.storage_path,size:file.size_bytes,mime_type:file.mime_type,
    updated_at:file.storage_updated_at??null,
    preview_url:urls.get(file.storage_path)??null,
   })),
  }});
 }
 if(op==="stylist_library_attach"){
  const paths=data.paths;
  if(!Array.isArray(paths)||paths.length===0||paths.length>20 ||
     !paths.every(path=>libraryPathIsValid(path) && !!imageMime(path)) ||
     new Set(paths).size!==paths.length)
   return errorResult(reply,"Выберите от 1 до 20 изображений из библиотеки");
  const added:string[]=[];
  const failures:{path:string;message:string}[]=[];
  for(const source of paths as string[]) {
   const split=source.lastIndexOf("/");
   const folder=split<0?"":source.slice(0,split);
   const filename=source.slice(split+1);
   // List only the exact folder with a restrictive search; do not accept
   // folder names or non-image objects as image references.
   // The selected key remains unchanged; labels always come from SQL.
   const {error:syncError}=await admin.rpc("local_stylist_library_sync",{p_folder:folder});
   if(syncError){
    console.error("Stylist library import sync failed",syncError.code);
    failures.push({path:source,message:"Не удалось обновить каталог библиотеки"});
    break;
   }
   const {data:original,error:catalogError}=await admin.from("stylist_library_files")
    .select("storage_path,original_filename,mime_type,size_bytes")
    .eq("storage_path",source).maybeSingle();
   if(catalogError||!original||
      original.mime_type!==imageMime(filename) ||
      Number(original.size_bytes)<=0||Number(original.size_bytes)>MAX_FILE){
    failures.push({path:source,message:"Исходная фотография недоступна или превышает 15 МБ"});
    break;
   }
   const ext=filename.toLowerCase().split(".").at(-1)??"";
   const slotId=crypto.randomUUID();
   // Uniquely identifies the task's linked asset; no object is written
   // to task-assets for imports from the shared library.
   const versionKey=`${taskId}/${slotId}/${crypto.randomUUID()}.${ext}`;
   // SQL parameter p_target remains for backwards-compatible RPC calls,
   // but it is a virtual authorization key, never a Storage copy target.
   const {data:result,error:recordError}=await admin.rpc("local_stylist_library_attach",{
    p_token:token,p_task_id:taskId,p_source:source,p_target:versionKey,
    p_filename:original.original_filename,p_mime:imageMime(filename),
   });
   if(recordError||!result?.ok){
    console.error("Stylist library registration failed",recordError?.code);
    failures.push({path:source,message:
     recordError?.code==="42501"?"Нет прав для добавления выбранных фотографий":
     recordError?.message?.startsWith("Нельзя прикрепить более 20")?
       "В галерее уже 20 фотографий":"Не удалось зарегистрировать фотографию"});
    break;
   }
   added.push(source);
  }
  return reply({data:{added,failures}});
 }
 return errorResult(reply,"Неизвестное действие с библиотекой");
}

/** Standalone uploads always enforce fresh CRM permissions before touching
 * the private Storage bucket. Originals are checked/sanitized like task photos.
 * Object paths are never supplied directly by the browser.
 */
export async function uploadStylistStorageImage(
 admin:SupabaseClient,token:string,folder:unknown,file:File,reply:Reply,
):Promise<Response>{
 const {data:authorized,error:authError}=await admin.rpc(
  "local_stylist_storage_manage_access",{p_token:token});
 if(authError||!authorized?.actor_id)
  return errorResult(reply,authError?.code==="28000"?"Сессия истекла":
   "Нет прав для изменения хранилища",authError?.code==="28000"?401:403);
 if(!libraryPathIsValid(folder,true))
  return errorResult(reply,"Некорректный путь папки");
 if(!libraryFileNameIsValid(file.name)||imageMime(file.name)!==file.type||
    file.size===0||file.size>MAX_FILE)
  return errorResult(reply,"Поддерживаются только JPEG, PNG, WebP и GIF до 15 МБ");
 const path=filePath(folder,file.name.normalize("NFC"));
 if(!libraryPathIsValid(path))
  return errorResult(reply,"Слишком длинный путь к файлу");
 if(folder){
  const {data:parent,error:parentError}=await admin.from("stylist_library_folders")
   .select("storage_path").eq("storage_path",folder).maybeSingle();
  if(parentError||!parent)return errorResult(reply,"Папка не найдена",404);
 }
 const clean=await sanitizeUploadedImage(file);
 const {error:uploadError}=await admin.storage.from(BUCKET).upload(path,clean,{
  upsert:false,contentType:file.type,
 });
 if(uploadError){
  console.error("Stylist Storage upload failed",uploadError.name);
  const duplicate=String((uploadError as {statusCode?:string}).statusCode)==="409"||
   /already exists|duplicate/i.test(uploadError.message);
  return errorResult(reply,duplicate?"Файл с таким именем уже существует":
   "Не удалось загрузить файл",duplicate?409:502);
 }
 const {error:syncError}=await admin.rpc("local_stylist_library_sync",{p_folder:folder});
 if(syncError)console.error("Stylist Storage upload catalog sync failed",syncError.code);
 return reply({data:{ok:true,path,filename:file.name,catalog_synced:!syncError}});
}
