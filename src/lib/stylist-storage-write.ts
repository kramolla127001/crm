/** Browser validation mirrors private Storage rules; Edge Function rechecks every byte. */
export const STYLIST_STORAGE_MAX_BYTES=15*1024*1024;
export const STYLIST_STORAGE_MIMES=["image/jpeg","image/png","image/webp","image/gif"] as const;
const EXTENSIONS:Record<string,string[]>={
 "image/jpeg":["jpg","jpeg"],"image/png":["png"],"image/webp":["webp"],"image/gif":["gif"],
};
export function validateStylistStorageFolderName(name:string):string|null {
 if(!name||name.length>100||name.trim()!==name||name.startsWith(".")||name.endsWith(".")||
    name==="."||name===".."||name.includes("/")||name.includes("\\")||
    Array.from(name).some(char=>{const code=char.charCodeAt(0);return code<=31||code===127;}))
  return "Название папки: 1–100 символов, без /, \\, точек в начале или конце";
 return null;
}
export function validateStylistStorageImage(file:Pick<File,"name"|"size"|"type">):string|null {
 if(!file.name||file.name.length>180||file.name.trim()!==file.name||
    file.name.startsWith(".")||file.name.includes("/")||file.name.includes("\\")||
    Array.from(file.name).some(char=>{const code=char.charCodeAt(0);return code<=31||code===127;}))
  return "Недопустимое название файла";
 if(file.size<=0||file.size>STYLIST_STORAGE_MAX_BYTES)
  return "Размер файла должен быть от 1 байта до 15 МБ";
 const ext=file.name.toLowerCase().split(".").at(-1)??"";
 if(!EXTENSIONS[file.type]?.includes(ext))
  return "Можно загружать только JPEG, PNG, WebP и GIF";
 return null;
}
