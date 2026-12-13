import {createFileRoute} from "@tanstack/react-router";
import {HardDrive,LockKeyhole} from "lucide-react";
import {useMe} from "@/hooks/use-auth";
import {canViewStylistStorage,canManageStylistStorage} from "@/lib/permissions";
import {StorageBrowser} from "@/components/storage/storage-browser";

export const Route=createFileRoute("/_app/storage")({component:StoragePage});

function StoragePage(){
 const me=useMe();
 if(!canViewStylistStorage(me))return <div role="alert" className="flex items-center gap-3 rounded-xl border p-5 text-sm">
  <LockKeyhole className="size-5 text-muted-foreground"/>
  Нет разрешения на просмотр хранилища. Обратитесь к администратору.
 </div>;
 return <div className="flex h-full min-h-0 min-w-0 flex-col gap-4">
  <div className="flex shrink-0 items-center gap-3">
   <span className="rounded-lg bg-primary/10 p-2 text-primary"><HardDrive className="size-5"/></span>
   <div>
    <h1 className="text-xl font-semibold">Хранилище</h1>
    <p className="text-sm text-muted-foreground">Библиотека стилиста · папки и фотографии</p>
   </div>
  </div>
  <StorageBrowser key={me.id} userId={me.id} canManage={canManageStylistStorage(me)}/>
 </div>;
}
