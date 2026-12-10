import { createFileRoute, redirect } from "@tanstack/react-router";
export const Route=createFileRoute("/_app/processes")({beforeLoad:()=>{throw redirect({to:"/canonical-boards",replace:true});},component:()=>null});
