import {createFileRoute,redirect} from "@tanstack/react-router";
// Retired interface: preserve old bookmarks without mounting old modules.
export const Route=createFileRoute("/_app/employees")({beforeLoad:()=>{throw redirect({to:"/organization",replace:true});},component:()=>null});
