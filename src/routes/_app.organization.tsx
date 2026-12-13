import {createFileRoute} from "@tanstack/react-router";
import {OrganizationWorkspace} from "@/components/admin/organization-workspace";
export const Route=createFileRoute("/_app/organization")({component:()=> <OrganizationWorkspace section="organization"/>});
