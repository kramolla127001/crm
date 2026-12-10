import {createFileRoute,redirect} from "@tanstack/react-router";
// Retired interface: preserve old bookmarks without mounting old modules.
export const Route=createFileRoute("/_app/analytics")({beforeLoad:()=>{throw redirect({to:"/canonical-analytics",replace:true});},component:()=>null});
