import { useRef, useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { ErrorState, LoadingState } from "@/components/common";
import { boardSaveProblems, getBoard, isBoardConfig, moveBoardColumn, saveBoard, setBoardStage,
  type BoardConfig, type BoardSave } from "@/lib/api/canonical-boards";
import { getProcessVersion, listProcessVersions, type ProcessSnapshot } from "@/lib/api/processes";

type Props = { userId: string; boardId: string | null; revision: string; onClose: () => void; onSaved: (board: BoardConfig) => void };

export function BoardEditor(props: Props) {
  const [newDraft] = useState<BoardSave | null>(() => props.boardId === null ? ({
    board_id: null, name: "", active: true, configuration_revision: props.revision,
    columns: [{id: crypto.randomUUID(), name: "", stage_ids: []}], allowed_roles: [],
  }) : null);
  const snapshot = useQuery({
    queryKey: ["canonical-board-editor", props.userId, props.boardId],
    queryFn: () => getBoard(props.boardId!),
    enabled: props.boardId !== null, retry: false, staleTime: 0, gcTime: 0,
    refetchOnWindowFocus: false, refetchOnReconnect: false,
  });
  if (newDraft) return <EditorForm {...props} initial={newDraft}/>;
  if (snapshot.isError) return <div className="space-y-2"><ErrorState error={snapshot.error} onRetry={() => snapshot.refetch()}/><Button variant="outline" onClick={props.onClose}>К доскам</Button></div>;
  if (snapshot.isPending || snapshot.isFetching) return <LoadingState/>;
  if (!isBoardConfig(snapshot.data)) return <div className="space-y-2"><p role="alert">Нет доступа к настройкам доски.</p><Button variant="outline" onClick={props.onClose}>К доскам</Button></div>;
  const b = snapshot.data;
  return <EditorForm {...props} initial={{board_id:b.id, name:b.name, active:b.active,
    configuration_revision:b.configuration_revision, columns:b.columns, allowed_roles:b.allowed_roles}}/>;
}

function EditorForm({ userId, initial, onClose, onSaved }: Props & { initial: BoardSave }) {
  const [draft, setDraft] = useState(initial);
  const [offset, setOffset] = useState(0);
  const [versionId, setVersionId] = useState("");
  const [columnId, setColumnId] = useState(initial.columns[0]?.id ?? "");
  const [stageLabels, setStageLabels] = useState<Record<string, string>>({});
  const [busy, setBusy] = useState(false);
  const [uncertain, setUncertain] = useState(false);
  const [error, setError] = useState("");
  const running = useRef(false);
  const catalog = useQuery({
    queryKey: ["canonical-board-catalog", userId, offset],
    queryFn: () => listProcessVersions(offset),
    retry: false, staleTime: 0, gcTime: 0,
    refetchOnWindowFocus: false, refetchOnReconnect: false,
  });
  const version = useQuery({
    queryKey: ["canonical-board-version", userId, versionId],
    queryFn: () => getProcessVersion(versionId),
    enabled: !!versionId, retry: false, staleTime: 0, gcTime: 0,
    refetchOnWindowFocus: false, refetchOnReconnect: false,
  });
  const roles = (catalog.data?.eligible_roles ?? []).filter(r => r.slug !== "superuser" && r.slug !== "pending");
  const eligible = roles.map(r => r.slug);
  const issues = catalog.data ? boardSaveProblems(draft, eligible, catalog.data.configuration_revision) : [];
  const selected = draft.columns.find(c => c.id === columnId);
  const loaded = version.data && version.data.version_id === versionId && version.data.published ? version.data : null;
  const staleVersion = loaded && loaded.configuration_revision !== draft.configuration_revision;
  const locked = busy || uncertain || catalog.isFetching || !catalog.data || catalog.isError ||
    catalog.data.configuration_revision !== draft.configuration_revision || !!staleVersion;
  const dirty = JSON.stringify(draft) !== JSON.stringify(initial);
  const roleOptions = [...roles, ...draft.allowed_roles.filter(slug => !eligible.includes(slug)).map(slug => ({slug, name: slug + " (недоступная роль)"}))];
  function patchColumn(id: string, name: string) {
    setDraft(old => ({...old, columns:old.columns.map(c => c.id === id ? {...c,name} : c)}));
  }
  function toggleStage(snapshot: ProcessSnapshot, id: string, checked: boolean) {
    if (locked || !selected || !snapshot.published || snapshot.configuration_revision !== draft.configuration_revision) return;
    const stage = snapshot.stages.find(s => s.id === id);
    if (!stage) return;
    const previous = draft.columns.find(c => c.stage_ids.includes(id));
    if (checked && previous && previous.id !== selected.id &&
        !window.confirm("Перенести этап из колонки «" + previous.name + "» в выбранную колонку?")) return;
    setStageLabels(old => ({...old,[id]:snapshot.name + " · v" + snapshot.version_no + " · " + stage.name}));
    setDraft(old => ({...old,columns:setBoardStage(old.columns,selected.id,id,checked)}));
  }
  function close() {
    if (running.current) return;
    if ((dirty || uncertain) && !window.confirm(uncertain ? "Результат сохранения неизвестен. Вернуться к списку и обновить данные?" : "Закрыть без сохранения изменений?")) return;
    onClose();
  }
  async function submit() {
    if (running.current || locked || issues.length || version.isFetching || (!dirty && draft.board_id !== null)) return;
    if (!window.confirm("Сохранить настройки доски? Доступ к доске не даёт прав на сами заявки.")) return;
    running.current = true;
    setBusy(true);setError("");
    try {
      const result = await saveBoard({...draft,name:draft.name.trim(),columns:draft.columns.map(c=>({...c,name:c.name.trim()}))});
      onSaved(result);
    } catch (e) {
      setError(e instanceof Error ? e.message : "Не удалось сохранить доску.");
      // Even if the server response was lost after commit, never blindly retry create/save.
      setUncertain(true);
    } finally { running.current = false;setBusy(false); }
  }
  return <section className="space-y-4 rounded-lg border bg-card p-4">
    <div className="flex flex-wrap items-center justify-between gap-2">
      <h2 className="font-semibold">{draft.board_id ? "Настройки доски" : "Новая доска"}</h2>
      <Button variant="outline" disabled={busy} onClick={close}>К доскам</Button>
    </div>
    <p className="text-sm text-muted-foreground">Колонки — представления этапов опубликованных версий. Изменение доски не изменяет заявки или процессы. Новые версии привязываются отдельно.</p>
    {error && <p role="alert" className="text-sm text-destructive">{error}</p>}
    {uncertain && <p role="alert" className="text-sm">Перед повторной записью вернитесь к списку и проверьте, сохранилась ли доска. Автоматического повтора нет.</p>}
    {catalog.isError ? <ErrorState error={catalog.error} onRetry={()=>catalog.refetch()}/> : catalog.isPending && <LoadingState/>}
    {(catalog.data && catalog.data.configuration_revision !== draft.configuration_revision) || staleVersion ? <p role="alert" className="text-sm text-destructive">Конфигурация изменилась. Закройте редактор и откройте актуальную версию.</p> : null}
    <fieldset disabled={locked} className="space-y-3">
      <label className="block text-sm font-medium">Название доски
        <Input className="mt-1" value={draft.name} maxLength={120} onChange={e=>setDraft(old=>({...old,name:e.target.value}))}/>
      </label>
      <label className="flex items-center gap-2 text-sm"><input type="checkbox" checked={draft.active} onChange={e=>setDraft(old=>({...old,active:e.target.checked}))}/>Активна (отключение скрывает доску у сотрудников)</label>
      <h3 className="font-medium">Колонки</h3>
      {draft.columns.map((column,i)=><div key={column.id} className="space-y-2 rounded-md border p-3">
        <label className="block text-sm">Колонка {i+1}
          <Input className="mt-1" maxLength={120} value={column.name} onChange={e=>patchColumn(column.id,e.target.value)}/>
        </label>
        <div className="flex flex-wrap gap-2">
          <Button type="button" variant="outline" size="sm" disabled={i===0} onClick={()=>setDraft(old=>({...old,columns:moveBoardColumn(old.columns,column.id,-1)}))}>Выше</Button>
          <Button type="button" variant="outline" size="sm" disabled={i===draft.columns.length-1} onClick={()=>setDraft(old=>({...old,columns:moveBoardColumn(old.columns,column.id,1)}))}>Ниже</Button>
          <Button type="button" variant="outline" size="sm" disabled={draft.columns.length===1} onClick={()=>{
            if(column.stage_ids.length && !window.confirm("Удалить колонку и её привязки? Заявки не удаляются."))return;
            const remaining=draft.columns.filter(c=>c.id!==column.id);
            setDraft(old=>({...old,columns:remaining}));
            if(columnId===column.id)setColumnId(remaining[0]?.id??"");
          }}>Удалить колонку</Button>
        </div>
        <p className="text-sm text-muted-foreground">Привязано этапов: {column.stage_ids.length}</p>
        {column.stage_ids.map(id=><div key={id} className="flex flex-wrap items-center gap-2 text-sm">
          <span className="break-all">{stageLabels[id] ?? (loaded?.stages.find(s=>s.id===id)?.name ? loaded.name + " · v" + loaded.version_no + " · " + loaded.stages.find(s=>s.id===id)?.name : id)}</span>
          <Button type="button" variant="ghost" size="sm" onClick={()=>setDraft(old=>({...old,columns:setBoardStage(old.columns,column.id,id,false)}))}>Убрать этап</Button>
        </div>)}
      </div>)}
      <Button type="button" variant="outline" disabled={draft.columns.length>=24} onClick={()=>{
        const id=crypto.randomUUID();
        setDraft(old=>({...old,columns:[...old.columns,{id,name:"",stage_ids:[]}]}));setColumnId(id);
      }}>Добавить колонку</Button>
      <div className="space-y-2 rounded-md border p-3">
        <h3 className="font-medium">Привязка опубликованных этапов</h3>
        <label className="block text-sm">Колонка
          <select className="mt-1 block w-full rounded-md border bg-background p-2" value={columnId} onChange={e=>setColumnId(e.target.value)}>
            {draft.columns.map((c,i)=><option key={c.id} value={c.id}>{c.name || "Колонка "+(i+1)}</option>)}
          </select>
        </label>
        <label className="block text-sm">Версия процесса
          <select className="mt-1 block w-full rounded-md border bg-background p-2" value={versionId} onChange={e=>setVersionId(e.target.value)}>
            <option value="">Выберите опубликованную версию</option>
            {catalog.data?.items.filter(v=>v.published).map(v=><option key={v.version_id} value={v.version_id}>{v.name} · v{v.version_no}{v.active?"":" (процесс отключён)"}</option>)}
          </select>
        </label>
        <div className="flex gap-2">
          <Button variant="outline" size="sm" disabled={offset===0} onClick={()=>{setVersionId("");setOffset(n=>Math.max(0,n-50));}}>Назад</Button>
          <Button variant="outline" size="sm" disabled={catalog.data?.next_offset==null} onClick={()=>{const next=catalog.data?.next_offset;if(next!=null){setVersionId("");setOffset(next);}}}>Далее</Button>
        </div>
        {versionId && (version.isError?<ErrorState error={version.error} onRetry={()=>version.refetch()}/>:version.isPending||version.isFetching?<LoadingState/>:loaded?
          loaded.stages.map(stage=><label key={stage.id} className="flex gap-2 text-sm"><input type="checkbox" disabled={!selected} checked={selected?.stage_ids.includes(stage.id)??false}
            onChange={e=>toggleStage(loaded,stage.id,e.target.checked)}/>{stage.name}{stage.is_terminal?" (завершение)":""}</label>):<p role="alert">Версия не опубликована.</p>)}
      </div>
      <div className="space-y-2 rounded-md border p-3">
        <h3 className="font-medium">Роли с доступом к доске</h3>
        {roleOptions.map(role=><label key={role.slug} className="flex gap-2 text-sm"><input type="checkbox" checked={draft.allowed_roles.includes(role.slug)}
          onChange={e=>setDraft(old=>({...old,allowed_roles:e.target.checked?[...new Set([...old.allowed_roles,role.slug])]:old.allowed_roles.filter(s=>s!==role.slug)}))}/>{role.name}</label>)}
        {!draft.allowed_roles.length && <p className="text-sm text-muted-foreground">Без назначенных ролей доска видна только системному владельцу; права на заявки не добавляются.</p>}
      </div>
    </fieldset>
    {issues.length>0&&<div className="space-y-1 text-sm text-muted-foreground">{issues.map(issue=><p key={issue}>{issue}</p>)}</div>}
    <Button type="button" disabled={locked||issues.length>0||(!dirty&&draft.board_id!==null)||version.isFetching} onClick={()=>void submit()}>{busy?"Сохранение…":"Сохранить доску"}</Button>
  </section>;
}
