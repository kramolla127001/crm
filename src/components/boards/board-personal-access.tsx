import {useEffect,useRef,useState} from "react";
import {useQuery,useQueryClient} from "@tanstack/react-query";
import {Button} from "@/components/ui/button";
import {Input} from "@/components/ui/input";
import {ErrorState,LoadingState} from "@/components/common";
import {BoardStageAccess} from "@/components/boards/board-stage-access";
import {BOARD_SCOPE_LABELS,getBoardAcl,saveBoardAcl,copyBoardTemplate,type AclDraft,type AclProfile,type BoardScope} from "@/lib/api/personal-permissions";
const blank=(kind:AclDraft["kind"]):AclDraft=>({id:null,kind,name:kind==="template"?"":null,employee_id:null,template_id:null,active:true,rules:[]});
export function BoardPersonalAccess({boardId,userId,disabled,onSaved,employeeId,onBusy}:{boardId:string;userId:string;disabled:boolean;onSaved:()=>void|Promise<void>;employeeId?:string;onBusy?:(busy:boolean)=>void}){
 const client=useQueryClient(),key=["crm-board-acl",userId,boardId];
 const query=useQuery({queryKey:key,queryFn:()=>getBoardAcl(boardId),retry:false,staleTime:0,refetchOnWindowFocus:false});
 const [draft,setDraft]=useState<AclDraft|null>(null),[draftRevision,setDraftRevision]=useState(""),[search,setSearch]=useState("");
 const [busy,setBusy]=useState(false),[error,setError]=useState(""),[notice,setNotice]=useState("");
 const [detailId,setDetailId]=useState<string|null>(null);
 const [copy,setCopy]=useState<{id:string;name:string;revision:string}|null>(null);
 const running=useRef(false);
 useEffect(()=>{onBusy?.(busy);return()=>onBusy?.(false);},[busy,onBusy]);
 if(query.isPending)return <LoadingState/>;
 if(query.isError||!query.data)return <ErrorState error={query.error} onRetry={()=>query.refetch()}/>;
 const data=query.data,templates=data.profiles.filter(p=>p.kind==="template"),members=data.profiles.filter(p=>p.kind==="member");
 const available=data.employees.filter(e=>(!employeeId||e.id===employeeId)&&!members.some(p=>p.employee_id===e.id));
 const visibleMembers=employeeId?members.filter(p=>p.employee_id===employeeId):members;
 const locked=disabled||busy||query.isFetching;
 const stale=!!draft&&draftRevision!==data.configuration_revision;
 function choose(p:AclDraft){setCopy(null);setDetailId(null);setDraft({...p,rules:p.rules.map(r=>({...r}))});setDraftRevision(data.configuration_revision);setError("");setNotice("");}
 function name(p:AclProfile){return p.kind==="template"?p.name??"Шаблон":data.employees.find(e=>e.id===p.employee_id)?.name??"Недоступный сотрудник";}
 function rule(operation:string,scope:BoardScope,value:string){setDraft(old=>old?{...old,rules:[...old.rules.filter(r=>r.operation!==operation||r.scope!==scope),...(value==="inherit"?[]:[{operation,scope,allowed:value==="allow"}])]}:null);}
 async function save(){
  if(!draft||locked||stale||running.current)return;
  if(draft.kind==="template"?((draft.name??"").trim().length<2):!draft.employee_id)return;
  if(employeeId&&(draft.kind!=="member"||draft.employee_id!==employeeId))return;
  running.current=true;setBusy(true);setError("");setNotice("");
  try{const receipt=await saveBoardAcl(boardId,draftRevision,draft);await client.cancelQueries({queryKey:key});const next=await getBoardAcl(boardId);client.setQueryData(key,next);const saved=next.profiles.find(p=>p.id===receipt.id);setDraft(saved??null);setDraftRevision(next.configuration_revision);setNotice("Настройки сохранены.");await onSaved();}
  catch(e){setError(e instanceof Error?e.message:"Не удалось сохранить настройки.");}
  finally{running.current=false;setBusy(false);}
 }
 async function duplicate(){
  if(!copy||locked||running.current||copy.revision!==data.configuration_revision||copy.name.trim().length<2)return;
  running.current=true;setBusy(true);setError("");setNotice("");
  try{const receipt=await copyBoardTemplate(boardId,copy.id,copy.name.trim(),copy.revision);await client.cancelQueries({queryKey:key});const next=await getBoardAcl(boardId);client.setQueryData(key,next);const saved=next.profiles.find(p=>p.id===receipt.id);setCopy(null);setDraft(saved??null);setDraftRevision(next.configuration_revision);setNotice("Создана отключённая копия шаблона. Проверьте правила перед включением.");await onSaved();}
  catch(e){setError(e instanceof Error?e.message:"Не удалось скопировать шаблон.");}
  finally{running.current=false;setBusy(false);}
 }
 const valid=!!draft&&(draft.kind==="template"?(draft.name??"").trim().length>=2:!!draft.employee_id);
 return <section className="space-y-4 rounded-lg border bg-card p-4" aria-label="Пользователи и доступ">
  <h3 className="font-semibold">Пользователи и доступ</h3>
  <p className="text-sm text-muted-foreground">{employeeId?"Настройка выбранного сотрудника. Новое членство отключено по умолчанию.":"Локальные шаблоны и персональные права этой доски."} Для заявок требуется настроенная версия процесса. Владелец имеет полный доступ.</p>
  <div className="flex flex-wrap gap-2">{!employeeId&&<Button variant="outline" disabled={locked} onClick={()=>choose(blank("template"))}>Новый шаблон</Button>}<Button disabled={locked||!available.length} onClick={()=>choose({...blank("member"),employee_id:employeeId??null,active:employeeId?false:true})}>Добавить сотрудника</Button><Button variant="outline" disabled={locked} onClick={()=>void query.refetch()}>Обновить</Button></div>
  {!available.length&&!visibleMembers.length&&<p className="text-sm text-muted-foreground">Нет сотрудников для добавления. Создайте их в разделе «Сотрудники» после подключения создания аккаунтов.</p>}
  {!employeeId&&<Input aria-label="Поиск участника или шаблона" placeholder="Поиск…" value={search} onChange={e=>setSearch(e.target.value)}/>}
  {(employeeId?[{title:"Персональная конфигурация",items:visibleMembers}]:[{title:"Локальные шаблоны",items:templates},{title:"Участники",items:members}]).map(group=><div key={group.title} className="space-y-2"><h4 className="text-sm font-medium">{group.title}</h4>{group.items.filter(p=>name(p).toLocaleLowerCase("ru-RU").includes(search.trim().toLocaleLowerCase("ru-RU"))).map(p=><button type="button" className="flex w-full items-center justify-between rounded-md border p-3 text-left text-sm hover:bg-accent/30" key={p.id} disabled={locked} onClick={()=>choose(p)}><span>{name(p)}{p.template_id?" · "+(templates.find(t=>t.id===p.template_id)?.name??"Шаблон недоступен"):""}</span><span className="text-muted-foreground">{p.active?"Активен":"Отключён"}</span></button>)}</div>)}
  {error&&<p role="alert" className="text-sm text-destructive">{error}</p>}
  {notice&&<p role="status" className="text-sm">{notice}</p>}
  {copy&&<div className="space-y-3 rounded-md border bg-background p-3">
   <h4 className="font-medium">Копирование шаблона</h4>
   <p className="text-sm text-muted-foreground">Копируются общие правила и действующие настройки опубликованных версий этой доски. Сотрудники не копируются. Новый шаблон будет отключён.</p>
   <label className="block text-sm">Название копии<Input maxLength={80} value={copy.name} disabled={locked} onChange={e=>setCopy({...copy,name:e.target.value})}/></label>
   {copy.revision!==data.configuration_revision&&<p role="alert" className="text-sm text-destructive">Конфигурация изменилась. Выберите исходный шаблон заново.</p>}
   <div className="flex gap-2"><Button disabled={locked||copy.revision!==data.configuration_revision||copy.name.trim().length<2} onClick={()=>void duplicate()}>Создать копию</Button><Button variant="outline" disabled={busy} onClick={()=>setCopy(null)}>Отмена</Button></div>
  </div>}
  {draft&&<div className="space-y-3 rounded-md border bg-background p-3"><h4 className="font-medium">{draft.kind==="template"?"Шаблон доступа":"Персональные разрешения"}</h4>
   {draft.kind==="template"?<label className="block text-sm">Название<Input maxLength={80} value={draft.name??""} disabled={locked} onChange={e=>setDraft({...draft,name:e.target.value})}/></label>:<>
    <label className="block text-sm">Сотрудник<select className="block w-full rounded-md border bg-background p-2" disabled={locked||!!draft.id||!!employeeId} value={draft.employee_id??""} onChange={e=>setDraft({...draft,employee_id:e.target.value||null})}><option value="">Выберите сотрудника</option>{(draft.id?data.employees.filter(e=>e.id===draft.employee_id):available).map(e=><option key={e.id} value={e.id}>{e.name}{e.active?"":" (неактивен)"}</option>)}</select></label>
    <label className="block text-sm">Шаблон<select className="block w-full rounded-md border bg-background p-2" disabled={locked} value={draft.template_id??""} onChange={e=>setDraft({...draft,template_id:e.target.value||null})}><option value="">Без шаблона</option>{templates.map(t=><option key={t.id} value={t.id} disabled={!t.active&&t.id!==draft.template_id}>{t.name}{t.active?"":" (отключён)"}</option>)}</select></label>
   </>}
   <label className="flex items-center gap-2 text-sm"><input type="checkbox" checked={draft.active} disabled={locked} onChange={e=>setDraft({...draft,active:e.target.checked})}/>Активен</label>
   <div className="overflow-x-auto"><table className="w-full min-w-[560px] text-sm"><thead><tr><th className="p-2 text-left">Операция</th>{(Object.keys(BOARD_SCOPE_LABELS) as BoardScope[]).map(s=><th className="p-2 text-left" key={s}>{BOARD_SCOPE_LABELS[s]}</th>)}</tr></thead><tbody>
    {data.operations.map(o=><tr key={o.key} className="border-t"><th className="p-2 text-left font-normal">{o.label}</th>{(Object.keys(BOARD_SCOPE_LABELS) as BoardScope[]).map(s=>{const own=draft.rules.find(r=>r.operation===o.key&&r.scope===s);const inherited=templates.find(t=>t.id===draft.template_id&&t.active)?.rules.find(r=>r.operation===o.key&&r.scope===s);return <td key={s} className="p-1">{o.scopes.includes(s)?<select aria-label={o.label+" — "+BOARD_SCOPE_LABELS[s]} className="w-full rounded border bg-background p-1 text-xs" disabled={locked} value={own===undefined?"inherit":own.allowed?"allow":"deny"} onChange={e=>rule(o.key,s,e.target.value)}><option value="inherit">{draft.kind==="member"?"Наследовать ("+(inherited?.allowed?"да":"нет")+")":"Не задано"}</option><option value="allow">Разрешить</option><option value="deny">Запретить</option></select>:<span className="text-muted-foreground">—</span>}</td>;})}</tr>)}
   </tbody></table></div>
   {stale&&<p role="alert" className="text-sm text-destructive">Конфигурация изменилась. Выберите профиль заново перед сохранением.</p>}
   <div className="flex flex-wrap gap-2"><Button disabled={locked||stale||!valid} onClick={()=>void save()}>Сохранить</Button>{draft.id&&<Button variant="outline" disabled={locked||stale||JSON.stringify(draft)!==JSON.stringify(data.profiles.find(p=>p.id===draft.id))} onClick={()=>{setDetailId(draft.id);setDraft(null);}}>Этапы, поля и переходы</Button>}{draft.id&&draft.kind==="template"&&<Button variant="outline" disabled={locked||stale||JSON.stringify(draft)!==JSON.stringify(data.profiles.find(p=>p.id===draft.id))} onClick={()=>{setCopy({id:draft.id!,name:((draft.name??"Шаблон").slice(0,72)+" — копия").slice(0,80),revision:data.configuration_revision});setDraft(null);setError("");setNotice("");}}>Копировать шаблон</Button>}<Button variant="outline" disabled={busy} onClick={()=>setDraft(null)}>Закрыть</Button></div>
  </div>}
  {detailId&&data.profiles.some(p=>p.id===detailId)&&<BoardStageAccess key={detailId} boardId={boardId} userId={userId} profile={data.profiles.find(p=>p.id===detailId)!} operations={data.operations} disabled={locked} onClose={()=>setDetailId(null)} onBusy={onBusy} onSaved={async()=>{await query.refetch();await onSaved();}}/>}
 </section>;
}
