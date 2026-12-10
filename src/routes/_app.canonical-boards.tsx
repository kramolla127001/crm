import { createFileRoute,redirect } from "@tanstack/react-router";
export const Route=createFileRoute("/_app/canonical-boards")({beforeLoad:()=>{throw redirect({to:"/requests",search:{view:"kanban"},replace:true});},component:()=>null});
