import {requestAccessRefresh} from "@/lib/request-access-refresh";
import { createFileRoute,useNavigate,Link } from "@tanstack/react-router";
import { useState,useRef,useEffect } from "react";
import { useQuery,useQueryClient } from "@tanstack/react-query";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { LoadingState,ErrorState } from "@/components/common";
import { useMe } from "@/hooks/use-auth";
import {useWorkspaceNavigation} from "@/hooks/use-workspace-navigation";
import { RequestBoardWorkspace } from "@/components/boards/request-board-workspace";
import { getBoard,boardCreationMatches,type BoardCreationContext } from "@/lib/api/canonical-boards";
import { readTaskListView,saveTaskListView,type TaskListView } from "@/lib/task-view-preference";
import { Columns3,Table2,RefreshCw } from "lucide-react";
import { RequestHandoff } from "@/components/requests/request-handoff";
import { TransitionCompletion } from "@/components/requests/transition-completion";
import { StageResponsibility } from "@/components/requests/stage-responsibility";
import { ResponsiblePicker,type ResponsibleChoice } from "@/components/requests/responsible-picker";
import { RequestFields,FieldControl,FieldSections,validFieldValue } from "@/components/requests/request-fields";
import { RequestActivity } from "@/components/requests/request-activity";
import { LocalApiError } from "@/lib/local-client";
import { prepareConfiguredCreateAttempt,completeCreateAttempt,discardCreateAttempt } from "@/lib/request-create-attempt";
import { listRequests,listCreationOptions,getRequest,createConfiguredRequest,getInitialFieldOptions,listInitialResponsibles,editRequestDescription,transitionRequest,setParticipant,setStageResponsibles,handoffRequestMany,setTransitionApproval,setRequestFields,type FieldValue,
 optionKey,optionLabel,blockedReason,requestRouteSearch,type RequestDetail,type CreateOption } from "@/lib/api/requests";

export const Route=createFileRoute("/_app/requests")({validateSearch:requestRouteSearch,component:RequestsPage});
function RequestsPage(){
 const me=useMe();
 const {request,view,board}=Route.useSearch();
 const navigation=useWorkspaceNavigation();
 if(!navigation.requestsAllowed)return <WorkspaceEntry navigation={navigation}/>;
 return <Workspace key={me.id} userId={me.id} selected={request??null} boardId={board??null} view={view??readTaskListView(me.id)}/>;
}
/** The existing login destination also serves as a neutral start page for
 * active employees without Canvas access. No request queries mount here. */
function WorkspaceEntry({navigation}:{navigation:ReturnType<typeof useWorkspaceNavigation>}){
 const [refreshing,setRefreshing]=useState(false);
 const available=[...navigation.items.filter(item=>item.to!=="/requests"&&item.show),...(navigation.administration.show?[navigation.administration]:[])];
 async function refresh(){
  if(refreshing)return;
  setRefreshing(true);
  try{await navigation.refresh();}finally{setRefreshing(false);}
 }
 return <section className="mx-auto max-w-3xl space-y-4">
  <h1 className="text-xl font-semibold">Рабочее пространство</h1>
  <div className="space-y-3 rounded-lg border bg-card p-5">
   {navigation.pending?<LoadingState label="Проверяем доступные разделы…"/>:navigation.failed?
    <p role="status" className="text-sm">Не удалось проверить доступ к одному или нескольким разделам. Попробуйте обновить данные.</p>:
    available.length?<p className="text-sm text-muted-foreground">Выберите доступный раздел. Доступ к Canvas пока не назначен.</p>:
    <><h2 className="font-semibold">Рабочие разделы пока недоступны</h2><p className="text-sm text-muted-foreground">Вы вошли в активную учётную запись. Для работы системный владелец должен назначить необходимые разрешения. Настройки личного профиля и выход доступны в меню учётной записи в рамках ваших полномочий.</p></>}
   {available.length>0&&<div className="grid gap-2 sm:grid-cols-2">{available.map(item=><Link key={item.to} to={item.to} className="flex items-center gap-3 rounded-md border p-3 text-sm font-medium hover:bg-accent/40"><item.icon className="size-5"/>{item.label}</Link>)}</div>}
   <Button variant="outline" type="button" disabled={refreshing} onClick={()=>void refresh()}><RefreshCw className="size-4"/>Проверить доступ</Button>
  </div>
 </section>;
}
function Workspace({userId,selected,boardId,view}:{userId:string;selected:string|null;boardId:string|null;view:TaskListView}){
 const client=useQueryClient();
 const [cursors,setCursors]=useState<(string|null)[]>([null]);
 const before=cursors[cursors.length-1]??null;
 const list=useQuery({queryKey:["canonical-requests",userId,before],queryFn:()=>listRequests(before),...requestAccessRefresh});
 const navigate=useNavigate({from:"/requests"});
 const mounted=useRef(false);
 useEffect(()=>{mounted.current=true;return()=>{mounted.current=false;};},[]);
 function setSelected(next:string|null,context:string|null=null){
  if(mounted.current)void navigate({search:next?{request:next,view,...(context?{board:context}:{})}:{view},replace:next===null,resetScroll:next!==null});
 }
 function changeView(next:TaskListView){
  if(view===next||!mounted.current)return;
  saveTaskListView(userId,next);
  void navigate({search:selected?{request:selected,view:next,...(boardId?{board:boardId}:{})}:{view:next},resetScroll:false});
 }
 const [creating,setCreating]=useState(false);
 const [creationBoard,setCreationBoard]=useState<{id:string;name:string;contexts:BoardCreationContext[]}|null>(null);
 function startCreate(board:{id:string;name:string;contexts:BoardCreationContext[]}|null){setCreationBoard(board);setCreating(true);setSelected(null);setOffset(0);setNotice("");}
 useEffect(()=>{if(selected)setCreating(false);},[selected]);
 const [offset,setOffset]=useState(0);
 const options=useQuery({queryKey:["canonical-create-options",userId,creationBoard?.id??null,offset],queryFn:()=>listCreationOptions(offset,creationBoard?.id),enabled:creating&&!selected,...requestAccessRefresh});
 const detail=useQuery({queryKey:["canonical-request-detail",userId,selected,boardId],queryFn:()=>getRequest(selected!,boardId),enabled:!!selected,...requestAccessRefresh});
 const [busy,setBusy]=useState(false);
 const [reload,setReload]=useState(false);
 const [error,setError]=useState("");
 const [notice,setNotice]=useState("");
 const running=useRef(false);
 async function mutate(fn:()=>Promise<void>){
  if(running.current||reload)return;
  running.current=true;setBusy(true);setError("");setNotice("");
  try{await fn();await client.invalidateQueries({queryKey:["canonical-requests",userId]});
   await client.invalidateQueries({queryKey:["canonical-request-detail",userId]});
   await client.invalidateQueries({queryKey:["canonical-request-fields",userId]});
   await client.invalidateQueries({queryKey:["canonical-create-options",userId]});
   await client.invalidateQueries({queryKey:["canonical-initial-responsibles",userId]});
   await client.invalidateQueries({queryKey:["canonical-create-fields",userId]});
   await client.invalidateQueries({queryKey:["canonical-participants",userId]});
   await client.invalidateQueries({queryKey:["canonical-handoff-candidates",userId]});
   await client.invalidateQueries({queryKey:["canonical-board-move-options",userId]});
   await client.invalidateQueries({queryKey:["canonical-history",userId]});
   await client.invalidateQueries({queryKey:["canonical-wip-audit",userId]});
   await client.invalidateQueries({queryKey:["canonical-board-cards",userId]});
   await client.invalidateQueries({queryKey:["canonical-board-wip",userId]});
  }catch(e){setError(e instanceof Error?e.message:"Не удалось выполнить операцию");setReload(true);}
  finally{running.current=false;setBusy(false);}
 }
 async function refresh(){
  if(running.current)return;running.current=true;setBusy(true);setNotice("");setError("");
  try{
   const results=await Promise.all([list.refetch(),...(selected?[detail.refetch()]:[]),...(creating?[options.refetch()]:[])]);
   if(results.some(v=>v.isError)){setError("Не удалось обновить данные.");return;}
   await client.invalidateQueries({queryKey:["canonical-request-fields",userId]});
   await client.invalidateQueries({queryKey:["canonical-create-fields",userId]});
   await client.invalidateQueries({queryKey:["canonical-initial-responsibles",userId]});
   await client.invalidateQueries({queryKey:["canonical-board-cards",userId]});
   await client.invalidateQueries({queryKey:["canonical-board-wip",userId]});
   await client.invalidateQueries({queryKey:["canonical-participants",userId]});
   await client.invalidateQueries({queryKey:["canonical-handoff-candidates",userId]});
   await client.invalidateQueries({queryKey:["canonical-history",userId]});
   await client.invalidateQueries({queryKey:["canonical-wip-audit",userId]});
   await client.invalidateQueries({queryKey:["canonical-board-move-options",userId]});
   await client.invalidateQueries({queryKey:["canonical-active-board-list",userId]});
   setReload(false);
  }finally{running.current=false;setBusy(false);}
 }
 const disabled=busy||reload;
 return <div className="space-y-3">
  {error&&<p role="alert" className="rounded-md border border-destructive/50 p-3 text-sm text-destructive">{error}</p>}
  {notice&&<p role="status" className="rounded-md border bg-muted p-3 text-sm">{notice}</p>}
  {reload&&<div className="space-y-2 rounded-md border p-3 text-sm"><p>Перед повторной записью обновите данные. Если создание прервалось, повторите отправку с теми же данными: ключ сохранён в этой вкладке.</p><Button variant="outline" disabled={busy} onClick={()=>void refresh()}>Обновить</Button></div>}
  {creating&&!selected&&<section className="space-y-3 rounded-lg border bg-card p-4">
   <div className="flex items-center justify-between"><h2 className="font-semibold">Новая заявка{creationBoard?" — "+creationBoard.name:""}</h2><Button variant="outline" disabled={busy} onClick={()=>setCreating(false)}>Закрыть</Button></div>
   <p className="text-sm text-muted-foreground">Повторная отправка с теми же данными не создаст дубль, пока операция не подтверждена. Ключ сохраняется в этой вкладке.</p>
   <Button type="button" variant="ghost" size="sm" disabled={busy} onClick={()=>{
    if(!window.confirm("Сбросить ключ предыдущей отправки? Заявка могла уже сохраниться. Сначала проверьте список; новая отправка может создать дубль."))return;
    try{discardCreateAttempt(window.sessionStorage,userId);setNotice("Ключ предыдущей отправки сброшен.");}
    catch(e){setError(e instanceof Error?e.message:"Не удалось сбросить ключ.");}
   }}>Сбросить незавершённую отправку</Button>
   {options.isError?<ErrorState error={options.error} onRetry={()=>options.refetch()}/>:options.isPending?<LoadingState/>:options.data&&<>
    <CreateEditor key={(creationBoard?.id??"all")+":"+offset} userId={userId} boardId={creationBoard?.id??null} options={options.data.items} accessRevision={options.data.access_revision} disabled={disabled||options.isFetching||!options.isFetchedAfterMount} onCreate={(option,title,description,employees,reason,version,values)=>void mutate(async()=>{
     const selectedBoard=creationBoard?.id??option.board_id;
     if(!selectedBoard)throw new Error("Сервер не подтвердил доску заявки.");
     {
      const current=await getBoard(selectedBoard);
      if(!current.active||!boardCreationMatches(current.creation_contexts,option.process_id,version))throw new Error("Доска или начальный этап изменились. Закройте форму и выберите доску заново.");
     }
     const operationId=await prepareConfiguredCreateAttempt(window.sessionStorage,userId,option,title,description,employees,reason,version,values);
     const created=await createConfiguredRequest(option,title,description,operationId,employees,reason,version,values,selectedBoard).catch(e=>{
       // Exact server capacity rejection guarantees transaction rollback;
       // only then may a new payload use a different key without manual discard.
       if(e instanceof LocalApiError&&e.status===409&&(e.code==="CRM_WIP_LIMIT"||e.code==="CRM_REQUIRED_FIELDS"))completeCreateAttempt(window.sessionStorage,userId,operationId);
       throw e;
     });
     completeCreateAttempt(window.sessionStorage,userId,operationId);
     setCreating(false);setCursors([null]);setNotice((created.replayed?"Найдена ранее созданная заявка № ":"Создана заявка № ")+created.number+".");setSelected(created.id,selectedBoard);
    })}/>
    <div className="flex gap-2"><Button variant="outline" disabled={disabled||offset===0||options.isFetching} onClick={()=>setOffset(Math.max(0,offset-100))}>Назад</Button>
     <Button variant="outline" disabled={disabled||options.data.next_offset===null||options.isFetching} onClick={()=>{if(options.data?.next_offset!=null)setOffset(options.data.next_offset);}}>Далее</Button></div>
   </>}
  </section>}
  {selected&&<section className="space-y-3 rounded-lg border bg-card p-4">
   <div className="flex items-center justify-between"><h2 className="font-semibold">Карточка заявки</h2><Button variant="outline" disabled={busy} onClick={()=>setSelected(null)}>Закрыть</Button></div>
   {detail.isError?<ErrorState error={detail.error} onRetry={()=>detail.refetch()}/>:detail.isPending||!detail.isFetchedAfterMount?<LoadingState/>:detail.data&&<RequestEditor key={detail.data.id+":"+detail.data.revision+":"+boardId+":"+(detail.data.access_revision??"unknown")+":"+String(detail.data.can_edit_description)} value={detail.data} userId={userId} boardId={boardId} disabled={disabled||detail.isFetching}
    onFields={patch=>void mutate(async()=>{await setRequestFields(detail.data.id,detail.data.revision,patch,boardId);setNotice("Поля сохранены.");})}
    onSave={description=>void mutate(async()=>{await editRequestDescription(detail.data.id,detail.data.revision,description,boardId);setNotice("Описание сохранено.");})}
    onTransition={(to,confirmed)=>void mutate(async()=>{await transitionRequest(detail.data.id,detail.data.revision,to,confirmed,boardId);setNotice("Этап изменён.");})}
    onResponsible={(employee,reason)=>void mutate(async()=>{await setStageResponsibles(detail.data.id,detail.data.revision,employee,reason,boardId);setNotice("Ответственные за этап изменены.");})}
    onApproval={(stage,approved)=>void mutate(async()=>{await setTransitionApproval(detail.data.id,detail.data.revision,stage,approved,boardId);setNotice(approved?"Подтверждение сохранено.":"Подтверждение отозвано.");})}
    onHandoff={(stage,confirmed,employee,reason)=>void mutate(async()=>{await handoffRequestMany(detail.data.id,detail.data.revision,stage,confirmed,employee,reason,boardId);setNotice("Этап и ответственность изменены.");})}
    onParticipant={(user,active,revision)=>void mutate(async()=>{await setParticipant(detail.data.id,revision,user,active,boardId);setNotice(active?"Участник назначен.":"Участник исключён.");})}/>}
  </section>}
  <RequestBoardWorkspace userId={userId} view={view} toolbar={<><div role="group" aria-label="Вид заявок" className="inline-flex items-center gap-1"><Button type="button" size="icon" className="h-8 w-8" variant={view==="kanban"?"default":"outline"} title="Canvas" aria-label="Canvas" aria-pressed={view==="kanban"} disabled={disabled||creating||!!selected} onClick={()=>changeView("kanban")}><Columns3 className="size-4"/></Button><Button type="button" size="icon" className="h-8 w-8" variant={view==="table"?"default":"outline"} title="Таблица" aria-label="Таблица" aria-pressed={view==="table"} disabled={disabled||creating||!!selected} onClick={()=>changeView("table")}><Table2 className="size-4"/></Button></div><Button size="icon" className="h-8 w-8" variant="outline" title="Обновить список" aria-label="Обновить список" disabled={busy} onClick={()=>void refresh()}><RefreshCw className="size-4"/></Button></>} onCreateRequest={startCreate} disabled={disabled||creating||!!selected} onOpenRequest={(id,context)=>{if(!busy){setSelected(id,context??null);setCreating(false);}}} allRequests={list.isError?<ErrorState error={list.error} onRetry={()=>list.refetch()}/>:list.isPending||list.isFetching?<LoadingState/>:list.data&&<section className="space-y-3 rounded-lg border bg-card p-4">
   <h2 className="font-semibold">Доступные заявки</h2>
   {!list.data.items.length?<p className="text-sm text-muted-foreground">Нет доступных заявок. Проверьте назначенные разрешения и области доступа.</p>:<div className="overflow-x-auto"><table className="w-full text-left text-sm">
    <thead className="border-b"><tr><th className="p-2">Номер</th><th className="p-2">Название</th><th className="p-2">Доска</th><th className="p-2">Этап</th><th className="p-2">Действие</th></tr></thead>
    <tbody>{list.data.items.map(row=><tr key={row.id} className="border-b last:border-0"><td className="p-2">{row.number}</td><td className="p-2">{row.title}</td><td className="p-2">{row.process_name}</td><td className="p-2">{row.stage_name}</td><td className="p-2"><Button size="sm" variant="outline" disabled={busy} onClick={()=>{setSelected(row.id);setCreating(false);}}>Открыть</Button></td></tr>)}</tbody>
   </table></div>}
   <div className="flex gap-2"><Button variant="outline" disabled={busy||cursors.length===1||list.isFetching} onClick={()=>setCursors(c=>c.slice(0,-1))}>Назад</Button>
    <Button variant="outline" disabled={busy||list.data.next_before===null||list.isFetching} onClick={()=>{const next=list.data?.next_before;if(next)setCursors(c=>[...c,next]);}}>Далее</Button></div>
  </section>}/>
 </div>;
}
function CreateEditor({options,accessRevision,userId,boardId,disabled,onCreate}:{options:CreateOption[];accessRevision?:string|undefined;userId:string;boardId:string|null;disabled:boolean;onCreate:(o:CreateOption,t:string,d:string,employees:string[],r:string|null,version:string,values:Record<string,string|boolean>)=>void}){
 const [chosen,setChosen]=useState("");
 const [title,setTitle]=useState("");
 const [description,setDescription]=useState("");
 const [override,setOverride]=useState(false);
 const [reason,setReason]=useState("");
 const option=options.find(o=>optionKey(o)===chosen);
 const [selection,setSelection]=useState<{context:string;items:ResponsibleChoice[]}|null>(null);
 const [employeeOffset,setEmployeeOffset]=useState(0);
 const context=option&&option.version_id&&typeof accessRevision==="string"?JSON.stringify([chosen,option.version_id,accessRevision]):null;
 const initial=useQuery({queryKey:["canonical-initial-responsibles",userId,boardId,chosen,employeeOffset,context],queryFn:()=>listInitialResponsibles(option!,employeeOffset,boardId),enabled:!!context,...requestAccessRefresh});
 const form=useQuery({queryKey:["canonical-create-fields",userId,boardId,chosen,context],queryFn:()=>getInitialFieldOptions(option!,boardId),enabled:!!context,...requestAccessRefresh});
 const page=initial.data&&context&&initial.data.access_revision===accessRevision&&initial.data.version_id===option?.version_id&&!initial.isError&&initial.isFetchedAfterMount?initial.data:undefined;
 const schema=form.data&&context&&form.data.access_revision===accessRevision&&form.data.version_id===option?.version_id&&!form.isError&&form.isFetchedAfterMount?form.data:undefined;
 const changedSelection=!!selection&&selection.items.length>0&&selection.context!==context;
 const employees=selection?.context===context&&page?.can_assign===true?selection.items:[];
 const selectionDenied=!!selection&&selection.items.length>0&&selection.context===context&&!!page&&!page.can_assign;
 function setEmployees(items:ResponsibleChoice[]){setSelection(context?{context,items}:null);}
 const [fieldDraft,setFieldDraft]=useState<{schemaKey:string;values:Record<string,string|boolean>}|null>(null);
 const schemaKey=schema?JSON.stringify([chosen,schema.version_id,schema.items.map(f=>[f.key,f.kind,f.options,f.required,f.editable])]):null;
 const stale=!!fieldDraft&&fieldDraft.schemaKey!==schemaKey;
 const values=fieldDraft?.values??{};
 const consistent=!!context&&!!page&&!!schema;
 const fieldsReady=!!schema&&!schema.blocked&&!form.isFetching&&!stale&&schema.items.every(f=>(!f.required||Object.hasOwn(values,f.key))&&validFieldValue(f,Object.hasOwn(values,f.key)?values[f.key]??null:null))&&Object.keys(values).every(k=>schema.items.some(f=>f.key===k));
 const [overrideContext,setOverrideContext]=useState<string|null>(null);
 const useOverride=page?.can_override_wip===true&&override&&context!==null&&overrideContext===context;
 const staleOverride=override&&(!useOverride)&&!!page;
 const ready=consistent&&fieldsReady&&!!option&&!!page&&!initial.isFetching&&!changedSelection&&!selectionDenied&&!staleOverride&&(!page.responsible_required||employees.length>0)&&(!employees.length||page.can_assign)&&(!useOverride||!!reason.trim());
 return <form className="space-y-3" onSubmit={e=>{e.preventDefault();if(!disabled&&option&&title.trim()&&ready&&schema)onCreate(option,title.trim(),description,employees.map(p=>p.id),useOverride?reason.trim():null,schema.version_id,values);}}>
  <label className="block text-sm">Доска и организационная область<select className="mt-1 block w-full rounded-md border bg-background p-2" value={option?chosen:""} disabled={disabled} onChange={e=>{setChosen(e.target.value);setSelection(null);setEmployeeOffset(0);setOverride(false);setOverrideContext(null);setReason("");setFieldDraft(null);}}><option value="">Выберите доску</option>{options.map(o=><option key={optionKey(o)} value={optionKey(o)}>{optionLabel(o)}</option>)}</select></label>
  {!options.length&&<p role="status" className="text-sm text-muted-foreground">Нет доступных вариантов создания. Нужна активная доска и разрешение на создание заявки.</p>}
  {chosen&&!option&&<p role="alert" className="text-sm">Выбранная доска или область больше не доступны на этой странице. Выберите актуальный вариант.</p>}
  {option&&!context&&<p role="alert" className="text-sm">Сервер не подтвердил конфигурацию создания. Обновите список.</p>}
  {context&&!initial.isFetching&&!form.isFetching&&!initial.isError&&!form.isError&&!consistent&&<p role="alert" className="text-sm">Снимки разрешений не совпадают. Обновите список и параметры создания.</p>}
  {(changedSelection||selectionDenied||staleOverride)&&<div className="space-y-2 rounded-md border p-3 text-sm"><p role="alert">Условия назначения или превышения WIP изменились. Подтвердите новый выбор.</p><Button type="button" variant="outline" disabled={disabled} onClick={()=>{setSelection(null);setEmployeeOffset(0);setOverride(false);setOverrideContext(null);setReason("");}}>Сбросить назначения и WIP</Button></div>}
  <label className="block text-sm">Название<Input className="mt-1" value={title} onChange={e=>setTitle(e.target.value)} maxLength={200} disabled={disabled}/></label>
  <label className="block text-sm">Описание<textarea className="mt-1 block w-full rounded-md border bg-background p-2" rows={4} maxLength={20000} value={description} disabled={disabled} onChange={e=>setDescription(e.target.value)}/></label>
  {context&&(initial.isError?<ErrorState error={initial.error} onRetry={()=>initial.refetch()}/>:initial.isPending||initial.isFetching?<LoadingState/>:page&&<>
   <p className="text-sm">{page.responsible_required?"На начальном этапе обязателен хотя бы один ответственный.":"Начальный этап допускает отсутствие ответственных."}{page.responsible_required&&!page.can_assign?" Нет разрешения на назначение.":""}</p>
   {page.can_assign&&<><ResponsiblePicker label="Ответственные при создании" selected={employees} candidates={page.items} disabled={disabled||changedSelection||selectionDenied} onChange={setEmployees}/>
    <div className="flex gap-2"><Button type="button" variant="outline" disabled={disabled||employeeOffset===0} onClick={()=>setEmployeeOffset(Math.max(0,employeeOffset-50))}>Предыдущие сотрудники</Button><Button type="button" variant="outline" disabled={disabled||page.next_offset===null} onClick={()=>{if(page.next_offset!==null)setEmployeeOffset(page.next_offset);}}>Следующие сотрудники</Button></div></>}
  </>)}
  {context&&(form.isError?<ErrorState error={form.error} onRetry={()=>form.refetch()}/>:form.isPending||form.isFetching?<LoadingState/>:schema&&<section className="space-y-2 rounded-md border p-3" aria-label="Поля новой заявки">
   {schema.blocked&&<p role="alert" className="text-sm">Не выполнены условия доступа к обязательным полям. Обратитесь к администратору.</p>}
   {stale?<><p role="alert">Версия или доступ к полям изменились. Проверьте новые условия.</p><Button type="button" disabled={disabled} onClick={()=>setFieldDraft(null)}>Сбросить значения полей</Button></>:<FieldSections items={schema.items} renderField={f=><FieldControl key={f.key} f={f} required={f.required} value={Object.hasOwn(values,f.key)?values[f.key]??null:null} disabled={disabled||schema.blocked} onChange={v=>{const next={...values};if(v===null)delete next[f.key];else next[f.key]=v;setFieldDraft({schemaKey:schemaKey!,values:next});}}/>}/>}
  </section>)}
  {!initial.isFetching&&page?.can_override_wip===true&&<label className="flex gap-2 text-sm"><input type="checkbox" checked={useOverride} disabled={disabled} onChange={e=>{setOverride(e.target.checked);setOverrideContext(e.target.checked?context:null);if(!e.target.checked)setReason("");}}/>Запросить превышение WIP при создании</label>}
  {!initial.isFetching&&useOverride&&<label className="block text-sm">Причина превышения при создании<textarea className="mt-1 block w-full rounded-md border bg-background p-2" maxLength={1000} value={reason} disabled={disabled} onChange={e=>setReason(e.target.value)}/></label>}
  <Button type="submit" disabled={disabled||!ready||!title.trim()}>Создать заявку</Button>
 </form>;
}
function RequestEditor({value,userId,boardId,disabled,onSave,onTransition,onResponsible,onHandoff,onApproval,onParticipant,onFields}:{value:RequestDetail;userId:string;boardId:string|null;disabled:boolean;onSave:(d:string)=>void;onTransition:(to:string,confirmed:boolean)=>void;onResponsible:(employee:string[],reason:string|null)=>void;onHandoff:(stage:string,confirmed:boolean,employee:string[],reason:string|null)=>void;onApproval:(stage:string,approved:boolean)=>void;onFields:(patch:Record<string,FieldValue>)=>void;onParticipant:(user:string,active:boolean,revision:string)=>void}){
 const [description,setDescription]=useState(value.description);
 const [fieldsDirty,setFieldsDirty]=useState(false);
 const descriptionDirty=description!==value.description;
 const dirty=descriptionDirty||fieldsDirty;
 return <div className="space-y-3">
  <h3 className="font-semibold">№ {value.number} · {value.title}</h3>
  <p className="text-sm text-muted-foreground">{value.process_name} / {value.stage_name}{value.terminal?" (завершена)":""}</p>
  <label className="block text-sm">Описание<textarea className="mt-1 block w-full rounded-md border bg-background p-2" rows={4} maxLength={20000} value={description} disabled={disabled||fieldsDirty||!value.can_edit_description} onChange={e=>setDescription(e.target.value)}/></label>
  {value.can_edit_description&&<Button variant="outline" disabled={disabled||fieldsDirty||!descriptionDirty} onClick={()=>onSave(description)}>Сохранить описание</Button>}
  <RequestFields accessRevision={value.access_revision} boardId={boardId} userId={userId} requestId={value.id} revision={value.revision} disabled={disabled||descriptionDirty} onDirty={setFieldsDirty} onSave={patch=>{setFieldsDirty(false);onFields(patch);}}/>
  <TransitionCompletion value={value} disabled={disabled||dirty} onApproval={onApproval}/>
  <h4 className="text-sm font-medium">Доступные переходы</h4>
  {dirty&&<p className="text-sm text-muted-foreground">Сначала сохраните или отмените изменения описания и полей.</p>}
  {!value.transitions.length&&<p className="text-sm text-muted-foreground">Нет разрешённых переходов на текущем этапе.</p>}
  <div className="flex flex-wrap gap-2">{value.transitions.map(t=><div key={t.to_stage_id} className="space-y-1">
   <Button variant="outline" disabled={disabled||dirty||!!t.blocked_reason||t.can_transition_without_responsibles!==true} onClick={()=>{if(t.require_confirmation&&!window.confirm("Выполнить переход: "+t.name+"?"))return;onTransition(t.to_stage_id,t.require_confirmation);}}>{t.name}</Button>
   {t.responsible_required&&<p className="text-xs text-muted-foreground">Используйте передачу с ответственными.</p>}
   {t.can_handoff===false&&<p className="text-xs text-muted-foreground">Недостаточно прав для изменения ответственности.</p>}
   {t.wip_capacity_reached===true&&<p className="text-xs text-muted-foreground">Достигнут лимит WIP. {t.can_override_wip===true?"Используйте передачу с указанием причины.":"Переход сейчас недоступен."}</p>}
   {t.blocked_reason&&<p className="text-xs text-muted-foreground">{blockedReason(t.blocked_reason)}</p>}
   {!!t.missing_required_fields?.length&&<p className="text-xs">Заполните: {t.missing_required_fields.map(f=>f.label).join(", ")}.</p>}
  </div>)}</div>
  {value.stage_responsibles!==undefined&&<StageResponsibility accessRevision={value.access_revision} boardId={boardId} requestId={value.id} userId={userId} revision={value.revision} current={value.stage_responsibles} required={value.responsible_required===true} canOverride={value.can_override_wip} canAssign={value.can_assign_responsible===true} disabled={disabled||dirty} onSave={onResponsible}/>} 
  {value.stage_responsibles!==undefined&&<RequestHandoff boardId={boardId} value={value} userId={userId} disabled={disabled||dirty} onHandoff={onHandoff}/>}
  <RequestActivity accessRevision={value.access_revision} boardId={boardId} canViewHistory={value.can_view_history} canViewParticipants={value.can_view_participants} canViewWipAudit={value.can_view_wip_audit} currentResponsibles={value.stage_responsible_ids} requestId={value.id} userId={userId} revision={value.revision} disabled={disabled||dirty} onParticipant={onParticipant}/>
 </div>;
}
