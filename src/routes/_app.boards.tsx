import { createFileRoute, redirect } from "@tanstack/react-router";

// Compatibility redirect for old bookmarks; the former board UI is retired.
export const Route=createFileRoute("/_app/boards")({beforeLoad:()=>{throw redirect({to:"/canonical-boards",replace:true});},component:()=>null});
