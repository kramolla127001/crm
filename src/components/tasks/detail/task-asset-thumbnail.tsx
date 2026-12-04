import { useEffect, useRef } from "react";
import { Image as ImageIcon } from "lucide-react";
import { SignedAssetImage } from "@/components/tasks/signed-asset-image";
import type { UploadItem } from "@/components/tasks/upload";
import type { AssetSlot } from "@/lib/types";

export function AssetThumbnail({slot,compact=false,localUpload}:{
 slot:AssetSlot;compact?:boolean;localUpload?:UploadItem|undefined;
}){
 const path=slot.current?.storage_path;
 const confirmedUploadPath=useRef<string|null>(null);
 useEffect(()=>{
  if(localUpload?.storagePath && path===localUpload.storagePath)
   confirmedUploadPath.current=localUpload.storagePath;
 },[path,localUpload?.storagePath]);
 // Reuse the in-browser blob during upload instead of showing the server
 // copy too early; otherwise fetch fresh signed URLs only near the viewport.
 const useLocal=!!localUpload?.preview && (
  localUpload.stage!=="done" || !localUpload.storagePath ||
  confirmedUploadPath.current!==localUpload.storagePath ||
  path===localUpload.storagePath
 );
 if(useLocal && localUpload?.preview)
  return <img src={localUpload.preview} alt={slot.current?.filename??"Материал"}
   className={compact?"h-16 w-16 rounded-md object-contain":"h-full w-full object-cover"}/>;
 if(!path)return <ImageIcon className="size-6 text-muted-foreground"/>;
 return <SignedAssetImage path={path} alt={slot.current?.filename??"Материал"}
  className={compact?"h-16 w-16 rounded-md object-contain":"h-full w-full object-cover"}/>;
}
