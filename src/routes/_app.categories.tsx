import { createFileRoute, redirect } from "@tanstack/react-router";

// Retain existing /categories bookmarks while displaying categories inside Administration.
export const Route = createFileRoute("/_app/categories")({
 beforeLoad: () => {
  throw redirect({to:"/employees",search:{tab:"categories"},replace:true});
 },
});
