import {createFileRoute,Link} from "@tanstack/react-router";
import {ArrowUpRight,Workflow,ShieldCheck,Network,PanelsTopLeft,Settings2,History,Users} from "lucide-react";
import {PageHeader} from "@/components/common";
import {useMe} from "@/hooks/use-auth";
import {settingsSections,type SettingsSection,type SettingsSectionId} from "@/lib/settings-navigation";

export const Route=createFileRoute("/_app/settings")({component:SettingsPage});
const icons:Record<SettingsSectionId,typeof Workflow>={roles:ShieldCheck,employees:Users,organization:Network,boards:PanelsTopLeft,audit:History,system:Settings2};
export function SettingsPage(){
 const me=useMe();
 const sections=settingsSections(me);
 if(!sections.length)return <div className="space-y-3"><PageHeader title="Настройки"/><p role="status">Недостаточно прав для администрирования.</p></div>;
 return <div className="space-y-6">
  <PageHeader title="Настройки CRM"/>
  <p className="max-w-3xl text-sm text-muted-foreground">Единая точка входа для управления конфигурацией. Доступность раздела не заменяет проверку разрешений и области доступа при выполнении операций.</p>
  <section className="space-y-3" aria-label="Настройки CRM"><div className="grid gap-3 md:grid-cols-2">{sections.map(s=><SectionLink key={s.id} section={s}/>)}</div></section>
 </div>;
}
function SectionLink({section}:{section:SettingsSection}){
 const Icon=icons[section.id];
 return <Link to={section.to} className="group flex items-start gap-3 rounded-lg border bg-card p-4 transition-colors hover:bg-accent/40 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring">
  <div className="rounded-md border bg-background p-2"><Icon className="size-5" aria-hidden="true"/></div>
  <div className="min-w-0 flex-1"><h3 className="font-medium">{section.title}</h3><p className="mt-1 text-sm text-muted-foreground">{section.description}</p></div>
  <ArrowUpRight className="size-4 shrink-0 text-muted-foreground" aria-hidden="true"/>
 </Link>;
}
