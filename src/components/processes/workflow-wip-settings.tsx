import { useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { Button } from "@/components/ui/button";
import { LoadingState,ErrorState } from "@/components/common";
import { getOrganization,type OrgSnapshot } from "@/lib/api/organization";
import { listWipRules,type WipRule,type WipRuleSave,type WipScope } from "@/lib/api/wip";
import type { ProcessStage } from "@/lib/api/processes";

type Props={userId:string;processId:string;revision:string;stages:ProcessStage[];disabled:boolean;onSave:(input:WipRuleSave)=>void;onReload:()=>void};
const scopeLabels:Record<WipScope,string>={global:"Вся доска",department:"Отдел",team:"Команда",employee:"Сотрудник"};
export function WorkflowWipSettings({userId,processId,revision,stages,disabled,onSave,onReload}:Props){
 const [open,setOpen]=useState(false);
 const [offset,setOffset]=useState(0);
 const [selected,setSelected]=useState<string|null>(null);
 const rules=useQuery({queryKey:["workflow-wip-rules",userId,processId,revision,offset],queryFn:()=>listWipRules(processId,offset),enabled:open,retry:false,staleTime:0,gcTime:0});
 const org=useQuery({queryKey:["workflow-wip-org",userId,revision],queryFn:getOrganization,enabled:open,retry:false,staleTime:0,gcTime:0});
 const current=rules.data?.items.find(r=>r.id===selected);
 const stale=!!rules.data&&!!org.data&&(rules.data.configuration_revision!==revision||org.data.configuration_revision!==revision);
 return <section className="space-y-3 rounded-lg border bg-card p-4">
  <h2 className="font-semibold">Жёсткие WIP-лимиты доски</h2>
  <Button type="button" variant="outline" disabled={disabled} onClick={()=>setOpen(!open)}>{open?"Закрыть WIP":"Настроить WIP"}</Button>
  {open&&<>
   <p className="text-sm text-muted-foreground">Правила действуют для заявок этой доски независимо от представления. Новое правило по умолчанию выключено. Завершённые этапы не учитываются.</p>
   {rules.isError?<ErrorState error={rules.error} onRetry={()=>rules.refetch()}/>:org.isError?<ErrorState error={org.error} onRetry={()=>org.refetch()}/>:rules.isPending||rules.isFetching||org.isPending||org.isFetching?<LoadingState/>:rules.data&&org.data&&<>
    {stale&&<div role="alert" className="text-sm">Конфигурация изменилась. <Button type="button" variant="outline" disabled={disabled} onClick={onReload}>Обновить настройки</Button></div>}
    <label className="block text-sm">Правило<select className="mt-1 block w-full rounded-md border bg-background p-2" value={selected??""} disabled={disabled||stale} onChange={e=>setSelected(e.target.value||null)}>
     <option value="">Выберите правило</option><option value="new">Новое правило</option>
     {rules.data.items.map(r=><option key={r.id} value={r.id}>{r.name} · {scopeLabels[r.scope]} · {r.capacity}{r.active?"":" (выключено)"}</option>)}
    </select></label>
    <div className="flex gap-2"><Button type="button" variant="outline" disabled={disabled||offset===0} onClick={()=>{setSelected(null);setOffset(Math.max(0,offset-50));}}>Предыдущие правила</Button><Button type="button" variant="outline" disabled={disabled||rules.data.next_offset===null} onClick={()=>{if(rules.data?.next_offset!==null&&rules.data?.next_offset!==undefined){setSelected(null);setOffset(rules.data.next_offset);}}}>Следующие правила</Button></div>
    {(selected==="new"||current)&&<RuleEditor key={(current?.id??"new")+":"+revision} rule={current} processId={processId} revision={revision} stages={stages} org={org.data} disabled={disabled||stale} onSave={onSave}/>}
   </>}
  </>}
 </section>;
}
function RuleEditor({rule,processId,revision,stages,org,disabled,onSave}:{rule?:WipRule|undefined;processId:string;revision:string;stages:ProcessStage[];org:OrgSnapshot;disabled:boolean;onSave:Props["onSave"]}){
 const [name,setName]=useState(rule?.name??"");
 const [scope,setScope]=useState<WipScope>(rule?.scope??"global");
 const [target,setTarget]=useState(rule?.department_id??rule?.team_id??rule?.employee_id??"");
 const [capacity,setCapacity]=useState(rule?.capacity.toString()??"");
 const [active,setActive]=useState(rule?.active??false);
 const [selected,setSelected]=useState<string[]>(rule?.stage_ids??[]);
 const currentStages=stages.filter(s=>!s.is_terminal);
 const otherStages=selected.filter(id=>!currentStages.some(s=>s.id===id));
 const targets=scope==="department"?org.departments.filter(d=>d.active):scope==="team"?org.teams.filter(t=>t.active&&org.departments.some(d=>d.id===t.department_id&&d.active)):scope==="employee"?org.employees.filter(e=>e.active&&!e.protected&&e.role!=="pending"&&org.roles.some(r=>r.slug===e.role&&r.active)):[];
 const availableTarget=scope==="global"||targets.some(t=>t.id===target);
 const unchangedRule=!!rule&&name.trim()===rule.name&&scope===rule.scope&&target===(rule.department_id??rule.team_id??rule.employee_id??"")&&Number(capacity)===rule.capacity&&selected.length===rule.stage_ids.length&&selected.every(id=>rule.stage_ids.includes(id));
 const disableUnavailable=unchangedRule&&!active;
 const valid=name.trim().length>0&&name.trim().length<=120&&/^[1-9][0-9]{0,6}$/.test(capacity)&&Number(capacity)<=1000000&&selected.length>0&&selected.length<=512&&(availableTarget||disableUnavailable);
 function save(){
  if(disabled||!valid)return;
  if(active&&!window.confirm("Сохранить активное ограничение? Оно будет применяться к новым поступлениям заявок в выбранные этапы."))return;
  const base={rule_id:rule?.id??null,process_id:processId,name:name.trim(),capacity:Number(capacity),active,stage_ids:selected,configuration_revision:revision};
  const input:WipRuleSave=scope==="employee"?{...base,scope,employee_id:target}:scope==="team"?{...base,scope,department_id:null,team_id:target}:scope==="department"?{...base,scope,department_id:target,team_id:null}:{...base,scope:"global",department_id:null,team_id:null};
  onSave(input);
 }
 return <form className="space-y-3 rounded-md border p-3" onSubmit={e=>{e.preventDefault();save();}}>
  <label className="block text-sm">Название правила<input className="mt-1 block w-full rounded-md border bg-background p-2" maxLength={120} value={name} disabled={disabled} onChange={e=>setName(e.target.value)}/></label>
  <label className="block text-sm">Область WIP<select className="mt-1 block w-full rounded-md border bg-background p-2" value={scope} disabled={disabled} onChange={e=>{setScope(e.target.value as WipScope);setTarget("");}}>
   {Object.entries(scopeLabels).map(([id,label])=><option key={id} value={id}>{label}</option>)}
  </select></label>
  {scope!=="global"&&<label className="block text-sm">Объект ограничения<select className="mt-1 block w-full rounded-md border bg-background p-2" value={target} disabled={disabled} onChange={e=>setTarget(e.target.value)}>
   <option value="">Выберите объект</option>{target&&!targets.some(t=>t.id===target)&&<option value={target} disabled>Недоступный объект</option>}{targets.map(t=><option key={t.id} value={t.id}>{t.name}</option>)}
  </select></label>}
  <label className="block text-sm">Максимум активных заявок<input className="mt-1 block w-full rounded-md border bg-background p-2" inputMode="numeric" value={capacity} disabled={disabled} onChange={e=>setCapacity(e.target.value)}/></label>
  <fieldset className="space-y-1" disabled={disabled}><legend className="font-medium text-sm">Колонки доски</legend>{currentStages.map(s=><label key={s.id} className="flex gap-2 text-sm"><input type="checkbox" checked={selected.includes(s.id)} onChange={e=>setSelected(old=>e.target.checked?[...new Set([...old,s.id])]:old.filter(id=>id!==s.id))}/>{s.name}</label>)}</fieldset>
  {otherStages.length>0&&<p className="text-xs text-muted-foreground">В правиле ещё {otherStages.length} связей с ранее созданными заявками. Они сохраняются без изменений.</p>}
  {!availableTarget&&rule&&<p role="status" className="text-sm text-muted-foreground">Объект ограничения недоступен. Можно выключить правило без изменения его параметров или выбрать доступный объект.</p>}
  <label className="flex gap-2 text-sm"><input type="checkbox" checked={active} disabled={disabled} onChange={e=>setActive(e.target.checked)}/>Активное жёсткое ограничение</label>
  <Button type="submit" disabled={disabled||!valid}>Сохранить правило WIP</Button>
 </form>;
}
