/** Russian category/folder labels are independent of immutable Storage keys. */
export interface RussianFolder {
 name:string;
 path:string;
 storage_name?:string;
}
export function normalizeRussianFolderName(input:string):string {
 return input.normalize("NFKC").trim().replace(/\s+/g," ").toLocaleLowerCase("ru-RU");
}
/** Match the product's Russian category against the FOLDER DISPLAY NAME,
 * never against its English Storage path. Ambiguous labels fail closed.
 */
export function folderForRussianCategory(
 categoryRu:string|null|undefined,
 folders:readonly RussianFolder[],
):string|null {
 const name=categoryRu?.trim();
 if(!name)return null;
 const exact=folders.filter(folder=>folder.name.trim()===name);
 if(exact.length===1)return exact[0]!.path;
 if(exact.length>1)return null;
 const normalized=normalizeRussianFolderName(name);
 const matches=folders.filter(folder=>normalizeRussianFolderName(folder.name)===normalized);
 return matches.length===1?matches[0]!.path:null;
}
