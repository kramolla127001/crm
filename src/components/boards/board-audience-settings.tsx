import {useRef,useState} from "react";
import {useQuery} from "@tanstack/react-query";
import {Button} from "@/components/ui/button";
import {ErrorState,LoadingState} from "@/components/common";
import {getBoardAudience,setBoardAudience,type BoardAudience} from "@/lib/api/canonical-boards";
import {getOrganization,type OrgSnapshot} from "@/lib/api/organization";

export function BoardAudienceSettings({userId,boardId,disabled,onSaved}:{userId:string;boardId:string;disabled:boolean;onSaved:()=>void}){
 const snapshot=useQuery({queryKey:["canonical-board-audience",userId,boardId],queryFn:async()=>{const audience=await getBoardAudience(boardId);const org=await getOrganization();return {audience,org};},retry:false,staleTime:0,gcTime:0,refetchOnWindowFocus:false});
 return <details className="rounded-md border p-3"><summary className="cursor-pointer font-medium">Аудитория доски</summary>
 {snapshot.isError?<ErrorState error={snapshot.error} onRetry={()=>snapshot.refetch()}/>:snapshot.isPending||snapshot.isFetching?<LoadingState/>:
 <AudienceForm key={snapshot.data.audience.configuration_revision} boardId={boardId} initial={snapshot.data.audience} org={snapshot.data.org} disabled={disabled} onSaved={()=>{onSaved();void snapshot.refetch();}} onReload={()=>snapshot.refetch()}/>}
 </details>;
}
function AudienceForm({boardId,initial,org,disabled,onSaved,onReload}:{boardId:string;initial:BoardAudience;org:OrgSnapshot;disabled:boolean;onSaved:()=>void;onReload:()=>unknown}){
 const [mode,setMode]=useState(initial.team_id?"team":initial.employee_id?"employee":"roles");
 const [target,setTarget]=useState(initial.team_id??initial.employee_id??"");
 const [busy,setBusy]=useState(false);
 const [uncertain,setUncertain]=useState(false);
 const [error,setError]=useState("");
 const running=useRef(false);
 const teams=org.teams.filter(t=>t.active&&org.departments.some(d=>d.id===t.department_id&&d.active));
 const employees=org.employees.filter(e=>e.active&&!e.protected&&!e.locked&&org.roles.some(r=>r.slug===e.role&&r.active));
 const options=mode==="team"?teams:employees;
 const stale=initial.configuration_revision!==org.configuration_revision;
 const locked=disabled||busy||uncertain||stale;
 const valid=mode==="roles"||options.some(o=>o.id===target);
 const draft:BoardAudience={team_id:mode==="team"?target:null,employee_id:mode==="employee"?target:null,configuration_revision:initial.configuration_revision};
 const dirty=draft.team_id!==initial.team_id||draft.employee_id!==initial.employee_id;
 async function save(){
  if(running.current||locked||!valid||!dirty)return;
  if(!window.confirm(mode==="roles"?"Снять ограничение по команде или сотруднику? Доступ получат все назначенные роли.":"Ограничить аудиторию доски? Остальные сотрудники потеряют доступ."))return;
  running.current=true;setBusy(true);setError("");
  try{await setBoardAudience(boardId,draft);onSaved();}
  catch(e){setUncertain(true);setError(e instanceof Error?e.message:"Не удалось сохранить аудиторию.");}
  finally{running.current=false;setBusy(false);}
 }
 return <div className="mt-2 space-y-3">
  <p className="text-sm text-muted-foreground">Ограничение применяется вместе с назначенными ролями, а не вместо них. Права на заявки остаются отдельными.</p>
  <fieldset disabled={locked} className="space-y-2">
   <label className="block text-sm">Тип аудитории<select className="mt-1 block w-full rounded-md border bg-background p-2" value={mode} onChange={e=>{setMode(e.target.value);setTarget("");}}>
    <option value="roles">Все назначенные роли</option><option value="team">Одна команда</option><option value="employee">Один сотрудник</option>
   </select></label>
   {mode!=="roles"&&<label className="block text-sm">Получатель доступа<select className="mt-1 block w-full rounded-md border bg-background p-2" value={target} onChange={e=>setTarget(e.target.value)}><option value="">Выберите</option>{target&&!valid&&<option value={target}>Недоступный получатель ({target})</option>}{options.map(o=><option key={o.id} value={o.id}>{o.name||o.id}</option>)}</select></label>}
  </fieldset>
  {stale&&<p role="alert" className="text-sm">Конфигурация изменилась. Обновите настройки.</p>}
  {error&&<p role="alert" className="text-sm">{error}</p>}
  <div className="flex flex-wrap gap-2"><Button disabled={locked||!valid||!dirty} onClick={()=>void save()}>Сохранить аудиторию</Button><Button variant="outline" disabled={busy||disabled} onClick={()=>void onReload()}>Обновить настройки аудитории</Button></div>
 </div>;
}
