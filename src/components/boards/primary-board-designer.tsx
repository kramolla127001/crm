import { useRef, useState } from "react";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { PageHeader, LoadingState, ErrorState } from "@/components/common";
import {AnalyticsPolicyEditor} from "@/components/processes/analytics-policy-editor";
import {policyProblems,pruneAnalyticsPolicy} from "@/lib/analytics-policy";
import { FormLayoutEditor } from "@/components/processes/form-layout-editor";
import { ProcessFieldsEditor } from "@/components/processes/process-fields-editor";
import { ProcessGraphEditor } from "@/components/processes/process-graph-editor";
import { WorkflowWipSettings } from "@/components/processes/workflow-wip-settings";
import { saveWipRule } from "@/lib/api/wip";
import { PublishedTransitionAccess } from "@/components/processes/published-transition-access";
import { useMe } from "@/hooks/use-auth";
import { LocalApiError } from "@/lib/local-client";
import {
  cloneProcessGraph, getPrimaryBoardContext, updatePrimaryBoard, type PrimaryBoardContext, createProcessRole, getProcessVersion, graphProblems, listProcessVersions, publishPrimaryBoard, saveProcessDraft, saveTransitionAccess,
  fieldProblems,transitionConditionProblems,transitionFieldConditions,formLayoutProblems,pruneFormLayout,type ProcessGraph, type ProcessSnapshot, type ProcessPage,
} from "@/lib/api/processes";



type EditorState = {
  processId: string | null; versionId: string | null; name: string;
  revision: string; versionNo: number | null; published: boolean;
  graph: ProcessGraph; savedGraph: string | null;
};
function graphOf(s: ProcessSnapshot): ProcessGraph {
  return { stages: s.stages, transitions: s.transitions, ...(s.fields!==undefined?{fields:s.fields}:{}),...(s.form_layout!==undefined?{form_layout:s.form_layout}:{}),...(s.analytics_policy!==undefined?{analytics_policy:s.analytics_policy}:{}) };
}
function fromSnapshot(s: ProcessSnapshot): EditorState {
  const graph = graphOf(s);
  return { processId: s.process_id, versionId: s.version_id, name: s.name, revision: s.configuration_revision,
    versionNo: s.version_no, published: s.published, graph, savedGraph: JSON.stringify(graph) };
}

export function PrimaryBoardDesigner({onClose,onPublished}:{onClose:()=>void;onPublished:(id:string)=>void}) {
  const me = useMe();
  // Transitional navigation guard only. The server verifies the bound owner.
  return me.role === "superuser" ? <Workspace key={me.id} ownerId={me.id} onClose={onClose} onPublished={onPublished}/> :
    <p>Конструктор досок доступен системному владельцу.</p>;
}
function Workspace({ ownerId,onClose,onPublished }: { ownerId: string;onClose:()=>void;onPublished:(id:string)=>void }) {
  const queryClient = useQueryClient();
  const [roleName, setRoleName] = useState("");
  const [boardRoles,setBoardRoles]=useState<string[]>([]);
  const [context,setContext]=useState<PrimaryBoardContext|null>(null);
  const [mapping,setMapping]=useState<Record<string,string>>({});
  const [offset, setOffset] = useState(0);
  const versions = useQuery({queryKey:["crm-process-editor", ownerId, offset], queryFn:()=>listProcessVersions(offset), retry:false, staleTime:0});
  const [editor, setEditor] = useState<EditorState | null>(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [notice, setNotice] = useState("");
  const [mustReload, setMustReload] = useState(false);
  const running = useRef(false);
  const dirty = editor !== null && !editor.published &&
    (editor.versionId === null || editor.savedGraph !== JSON.stringify(editor.graph));
  async function run(work: () => Promise<void>, mutation = false) {
    if (running.current) return;
    running.current = true;
    setBusy(true); setError(""); setNotice("");
    try { await work(); }
    catch (e) {
      setError(e instanceof Error ? e.message : "Не удалось выполнить операцию");
      // A stale revision must not be silently rebased. A network failure
      // after a mutation may mean the server committed; reload before retry.
      if ((e instanceof LocalApiError && e.status === 409) ||
        (mutation && (!(e instanceof LocalApiError) || e.status === 0 || e.status >= 500))) setMustReload(true);
    } finally { running.current = false; setBusy(false); }
  }
  async function open(versionId: string) {
    await run(async()=> { const s=await getProcessVersion(versionId); setEditor(fromSnapshot(s)); setBoardRoles([]); setMapping({}); setContext(null); if(s.published||s.version_no>1){setContext(await getPrimaryBoardContext(versionId));} setMustReload(false); });
  }
  function close() {
    if (dirty && !window.confirm("Закрыть редактор без сохранения изменений?")) return;
    setEditor(null); setMustReload(false); setError(""); setNotice("");
    void versions.refetch();
  }
  if (!editor && versions.isPending) return <LoadingState/>;
  if (!editor && versions.error) return <div className="space-y-4">
    <div className="flex items-center justify-between gap-2"><PageHeader title="Схемы досок"/><Button variant="outline" type="button" disabled={busy} onClick={()=>{if(!dirty||window.confirm("Выйти без сохранения изменений?"))onClose();}}>К доскам</Button></div>
    <p className="text-sm text-muted-foreground">Для работы редактора требуется новая серверная модель CRM. Старый API не используется.</p>
    <ErrorState error={versions.error} onRetry={()=>versions.refetch()}/>
  </div>;
  const page = versions.data;
  return <div className="space-y-5">
    <div className="flex items-center justify-between gap-2"><PageHeader title="Схемы досок"/><Button variant="outline" type="button" disabled={busy} onClick={()=>{if(!dirty||window.confirm("Выйти без сохранения изменений?"))onClose();}}>К доскам</Button></div>
    {error && <p role="alert" className="rounded-md border border-destructive/50 p-3 text-sm text-destructive">{error}</p>}
    {notice && <p role="status" className="rounded-md border bg-muted p-3 text-sm">{notice}</p>}
    {mustReload && <div role="alert" className="flex flex-wrap items-center gap-3 rounded-md border p-3 text-sm">
      <span>Настройки могли измениться. Загрузите актуальную версию перед повтором.</span>
      <Button type="button" variant="outline" disabled={busy} onClick={()=>{
        if (!window.confirm("Обновить данные? Несохранённые изменения будут потеряны.")) return;
        const id=editor?.versionId;
        if(id) void open(id);
        else {setEditor(null);setMustReload(false);void versions.refetch();}
      }}>Обновить данные</Button>
    </div>}
    {!editor && page && <>
      <div className="flex flex-wrap items-center justify-between gap-3">
        <p className="text-sm text-muted-foreground">Создавайте основную доску: её колонки и связи определяют жизненный цикл заявки.</p>
        <Button type="button" disabled={busy || versions.isFetching} onClick={()=>{
          setError("");setNotice("");setMustReload(false);setBoardRoles([]);setContext(null);setMapping({});
          setEditor({processId:null,versionId:null,name:"",revision:page.configuration_revision,versionNo:null,published:false,
            graph:{stages:[],transitions:[],fields:[],form_layout:{},analytics_policy:{}},savedGraph:null});
        }}>Новая схема доски</Button>
      </div>
      <div className="overflow-x-auto rounded-lg border bg-card">
        <table className="w-full text-left text-sm">
          <thead className="border-b bg-muted/50"><tr><th className="p-3">Доска</th><th className="p-3">Версия</th><th className="p-3">Состояние</th><th className="p-3">Действия</th></tr></thead>
          <tbody>{page.items.map(v=><tr key={v.version_id} className="border-b last:border-0">
            <td className="p-3 font-medium">{v.name}</td><td className="p-3">{v.version_no}</td>
            <td className="p-3">{v.published?"Опубликована":"Черновик"}{v.active?"":" · Отключён"}</td>
            <td className="p-3"><Button size="sm" variant="outline" type="button" disabled={busy} onClick={()=>void open(v.version_id)}>{v.published?"Открыть":"Редактировать"}</Button></td>
          </tr>)}</tbody>
        </table>
        {!page.items.length && <p className="p-6 text-center text-sm text-muted-foreground">Схемы досок пока не созданы.</p>}
      </div>
      <div className="flex items-center justify-between gap-2">
        <Button variant="outline" disabled={offset===0||busy} onClick={()=>setOffset(Math.max(0,offset-50))}>Назад</Button>
        <span className="text-sm text-muted-foreground">Страница {Math.floor(offset/50)+1}</span>
        <Button variant="outline" disabled={page.next_offset===null||busy} onClick={()=>{if(page.next_offset!==null)setOffset(page.next_offset);}}>Далее</Button>
      </div>
    </>}
    {editor && <>
      <div className="flex flex-wrap items-end justify-between gap-3 rounded-lg border bg-card p-4">
        <div className="min-w-52 flex-1">
          {editor.processId===null ? <label className="block text-sm font-medium">Название доски
            <Input className="mt-1" value={editor.name} maxLength={120} disabled={busy||mustReload}
              onChange={e=>setEditor({...editor,name:e.target.value})}/>
          </label> : <h2 className="font-semibold">{editor.name}</h2>}
          <p className="mt-1 text-sm text-muted-foreground">{editor.published?"Опубликована":editor.versionId?"Черновик":"Новый черновик"}{editor.versionNo!==null?" · Версия "+editor.versionNo:""}{dirty?" · Есть несохранённые изменения":""}</p>
        </div>
        <div className="flex flex-wrap gap-2">
          <Button type="button" variant="outline" disabled={busy} onClick={close}>К списку</Button>
          {editor.published ? <Button type="button" disabled={busy||mustReload||!context||context.latest_version_id!==editor.versionId||context.configuration_revision!==editor.revision} onClick={()=>{if(!context)return;const graph=cloneProcessGraph(editor.graph);const next:Record<string,string>={};editor.graph.stages.forEach((s,i)=>{const column=context.board.columns.find(c=>c.stage_ids.includes(s.id));const cloned=graph.stages[i];if(column&&cloned)next[cloned.id]=column.id;});setMapping(next);setEditor({...editor,versionId:null,versionNo:null,published:false,graph,savedGraph:null});}}>Создать новую версию</Button> : <>
            <Button type="button" variant="outline" disabled={busy||mustReload||!editor.name.trim()||editor.graph.stages.some(s=>!s.name.trim())||fieldProblems(editor.graph.fields??[],editor.graph.stages).length>0||policyProblems(editor.graph.analytics_policy,editor.graph.stages).length>0||formLayoutProblems(editor.graph.form_layout,editor.graph.fields??[]).length>0||editor.graph.transitions.some(e=>transitionConditionProblems(e,editor.graph.fields??[]).length>0)} onClick={()=>void run(async()=>{
              const s=await saveProcessDraft({configuration_revision:editor.revision,process_id:editor.processId,version_id:editor.versionId,
                name:editor.processId===null?editor.name.trim():null,graph:editor.graph});
              setEditor(fromSnapshot(s));setNotice("Черновик сохранён.");
              void versions.refetch();
            },true)}>Сохранить черновик</Button>
            <Button type="button" disabled={busy||mustReload||dirty||!editor.versionId||graphProblems(editor.graph).length>0||editor.graph.stages.length>24||editor.versionNo===null||(editor.versionNo>1&&(!context||editor.graph.stages.some(s=>!mapping[s.id])||new Set(editor.graph.stages.map(s=>mapping[s.id])).size!==editor.graph.stages.length))} onClick={()=>{
              const id=editor.versionId;
              if(!id||!window.confirm("Опубликовать схему доски? Старые заявки останутся на своих версиях."))return;
              void run(async()=>{
                const board=editor.versionNo===1?await publishPrimaryBoard(id,editor.revision,boardRoles):await updatePrimaryBoard(id,editor.revision,Object.fromEntries(editor.graph.stages.map(s=>{const column=mapping[s.id];if(!column)throw new Error("Укажите соответствие для всех колонок.");return [s.id,column];})));
                onPublished(board.id);
              },true);
            }}>Опубликовать доску</Button>
          </>}
        </div>
      </div>
      {!editor.published&&context&&<section className="space-y-2 rounded-lg border bg-card p-4"><h2 className="font-semibold">Соответствие колонок</h2><p className="text-sm text-muted-foreground">Сохраните существующую колонку или явно создайте новую. Старые этапы остаются доступны. После повторного открытия черновика сопоставление нужно указать заново.</p>{editor.graph.stages.map(s=><label key={s.id} className="block text-sm">{s.name}<select className="ml-2 rounded border bg-background p-1" disabled={busy||mustReload} value={mapping[s.id]??""} onChange={e=>setMapping(old=>({...old,[s.id]:e.target.value}))}><option value="">Выберите колонку</option><option value={s.id}>Создать новую колонку</option>{context.board.columns.filter(c=>c.id!==s.id).map(c=><option key={c.id} value={c.id}>{c.name}</option>)}</select></label>)}</section>}
      {!editor.published && !context && <section className="space-y-2 rounded-lg border bg-card p-4"><h2 className="font-semibold">Доступ к основной доске</h2><p className="text-sm text-muted-foreground">Выберите роли, которым будет доступна доска. Без выбора доступ сохраняется только у владельца. Права на заявки проверяются отдельно.</p>{(page?.eligible_roles??[]).map(role=><label key={role.slug} className="flex gap-2 text-sm"><input type="checkbox" disabled={busy||mustReload} checked={boardRoles.includes(role.slug)} onChange={e=>setBoardRoles(old=>e.target.checked?[...old,role.slug]:old.filter(x=>x!==role.slug))}/>{role.name}</label>)}{editor.graph.stages.length>24&&<p role="alert">Основная доска поддерживает до 24 колонок.</p>}</section>}
      {!editor.published && <section className="space-y-2 rounded-lg border bg-card p-4">
        <h2 className="font-semibold">Роли для переходов</h2>
        <p className="text-sm text-muted-foreground">{page?.eligible_roles.length ? "Создайте дополнительную роль при необходимости." : "Нет активных пользовательских ролей. Создайте первую роль, чтобы назначить её переходу."} Новая роль не получает разрешений автоматически.</p>
        <form className="flex flex-wrap items-end gap-2" onSubmit={e=>{
          e.preventDefault();
          if(busy||mustReload||roleName.trim().length<2)return;
          void run(async()=>{
            const created=await createProcessRole(roleName.trim(),editor.revision);
            await queryClient.cancelQueries({queryKey:["crm-process-editor",ownerId]});
            queryClient.setQueriesData<ProcessPage>({queryKey:["crm-process-editor",ownerId]},old=>old?{
              ...old,configuration_revision:created.configuration_revision,
              eligible_roles:[...old.eligible_roles.filter(r=>r.slug!==created.role.slug),created.role]
            }:old);
            setEditor(old=>old?{...old,revision:created.configuration_revision}:old);
            setRoleName("");setNotice("Роль создана. Выберите её в настройках перехода.");
            void versions.refetch();
          },true);
        }}>
          <label className="min-w-52 flex-1 text-sm">Название новой роли
            <Input className="mt-1" value={roleName} maxLength={80} disabled={busy||mustReload}
              placeholder="Например, Исполнитель" onChange={e=>setRoleName(e.target.value)}/>
          </label>
          <Button type="submit" variant="outline" disabled={busy||mustReload||roleName.trim().length<2}>Создать роль</Button>
        </form>
      </section>}
      {editor.published&&editor.versionId&&<PublishedTransitionAccess key={editor.versionId+":"+editor.revision}
        graph={editor.graph} roles={page?.eligible_roles??[]} disabled={busy||mustReload||!page||versions.isFetching||versions.isError}
        onSave={(edge,roles)=>{const id=editor.versionId;if(!id)return;
          void run(async()=>{
            await saveTransitionAccess(id,editor.revision,edge,roles);
            setMustReload(true);
            setEditor(fromSnapshot(await getProcessVersion(id)));
            setMustReload(false);setNotice("Доступ к переходу сохранён.");
            void versions.refetch();
          },true);
        }}/>}
      {editor.published&&editor.versionId&&editor.processId&&<WorkflowWipSettings key={editor.versionId+":"+editor.revision} userId={ownerId} processId={editor.processId} revision={editor.revision} stages={editor.graph.stages} disabled={busy||mustReload}
        onReload={()=>{if(editor.versionId)void open(editor.versionId);}}
        onSave={input=>{const id=editor.versionId;if(!id)return;void run(async()=>{
          await saveWipRule(input);setMustReload(true);setEditor(fromSnapshot(await getProcessVersion(id)));setMustReload(false);setNotice("Правило WIP сохранено.");void versions.refetch();
        },true);}}/>}
      {editor.graph.fields!==undefined&&<ProcessFieldsEditor fields={editor.graph.fields} stages={editor.graph.stages} roles={page?.eligible_roles??[]} readOnly={editor.published||busy||mustReload}
        onChange={fields=>{if(editor.graph.transitions.some(e=>transitionFieldConditions(e).some(c=>!fields.some(f=>f.key===c.field_key)))){setError("Сначала удалите условия переходов, которые ссылаются на это поле.");return;}const removesRequired=editor.graph.transitions.some(e=>(e.required_field_keys??[]).some(k=>!fields.some(f=>f.key===k)));if(removesRequired&&!window.confirm("Удаление поля также удалит его из условий переходов. Продолжить?"))return;setEditor(old=>old?{...old,graph:{...old.graph,fields,...(old.graph.form_layout!==undefined?{form_layout:pruneFormLayout(old.graph.form_layout,fields)}:{}),transitions:old.graph.transitions.map(e=>({...e,...(e.required_field_keys!==undefined?{required_field_keys:e.required_field_keys.filter(k=>fields.some(f=>f.key===k))}:{})}))}}:old);}}/>}
      {editor.graph.form_layout!==undefined&&<FormLayoutEditor layout={editor.graph.form_layout} fields={editor.graph.fields??[]} roles={page?.eligible_roles??[]} stages={editor.graph.stages} readOnly={editor.published||busy||mustReload} onChange={form_layout=>setEditor(old=>old?{...old,graph:{...old.graph,form_layout}}:old)}/>}
      {editor.graph.analytics_policy!==undefined&&<AnalyticsPolicyEditor policy={editor.graph.analytics_policy} stages={editor.graph.stages} readOnly={editor.published||busy||mustReload} onChange={analytics_policy=>setEditor(old=>old?{...old,graph:{...old.graph,analytics_policy}}:old)}/>}
      <ProcessGraphEditor key={editor.versionId??"new"} graph={editor.graph} roles={page?.eligible_roles??[]}
        readOnly={editor.published||busy||mustReload} onChange={graph=>setEditor(old=>old?{...old,graph:{...graph,...(graph.analytics_policy!==undefined?{analytics_policy:pruneAnalyticsPolicy(graph.analytics_policy,graph.stages)}:{})}}:old)}/>
    </>}
  </div>;
}
