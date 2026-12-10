import {createFileRoute,redirect} from "@tanstack/react-router";
// Retired interface: preserve old bookmarks without mounting old modules.
export const Route=createFileRoute("/_app/categories")({beforeLoad:()=>{throw redirect({to:"/settings",replace:true});},component:()=>null});
