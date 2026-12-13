import { gateway, uploadLocalStylistStorageImage } from "../local-client";

/** Shared stylist reference library (private Supabase Storage via CRM Gateway). */
export interface StylistLibraryFolder {type:"folder";name:string;path:string;storage_name?:string}
export interface StylistLibraryBreadcrumb {path:string;name:string}
export interface StylistLibraryFile {
 type:"file";name:string;storage_name?:string;path:string;size:number;mime_type:string;
 updated_at:string|null;preview_url:string|null;
}
export interface StylistLibraryPage {
 ok:boolean;folder:string;offset:number;has_more:boolean;can_manage?:boolean;
 suggested_folder?:string|null;
 breadcrumbs?:StylistLibraryBreadcrumb[];
 folders:StylistLibraryFolder[];files:StylistLibraryFile[];
}
export interface StylistLibraryImportResult {
 added:string[];
 failures:{path:string;message:string}[];
}
export const fetchStylistLibrary=(taskId:string,folder:string,offset:number,search:string)=>
 gateway<StylistLibraryPage>("stylist_library_list",{
  task_id:taskId,folder,offset,search,
 });
/** Read-only explorer with its own storage.view grant, independent of a task. */
export const fetchStylistStorage=(folder:string,offset:number,search:string)=>
  gateway<StylistLibraryPage>("stylist_storage_list",{folder,offset,search});
export const createStylistStorageFolder=(folder:string,name:string)=>
  gateway<{ok:boolean;path:string;name:string}>("stylist_storage_mkdir",{folder,name});
export const uploadStylistStorageFile=uploadLocalStylistStorageImage;
export const attachStylistLibraryPhotos=(taskId:string,paths:readonly string[])=>
 gateway<StylistLibraryImportResult>("stylist_library_attach",{task_id:taskId,paths});
