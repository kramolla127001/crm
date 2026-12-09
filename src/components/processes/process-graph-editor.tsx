import {TransitionConditionGroupsEditor} from "@/components/processes/field-conditions-editor";
import { useState } from "react";
import { BoardGraphCanvas } from "@/components/boards/board-graph-canvas";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import {
  graphProblems, workflowFeasibilityWarnings, removeProcessStage, type EditorRole, type ProcessGraph, type ProcessStage, type ProcessTransition,
} from "@/lib/api/processes";

type Props = {
  graph: ProcessGraph; onChange: (graph: ProcessGraph) => void; roles: EditorRole[]; readOnly: boolean;
};
const edgeKey = (e: ProcessTransition) => e.from_stage_id + ":" + e.to_stage_id;

export function ProcessGraphEditor({ graph, onChange, roles, readOnly }: Props) {
  const [from, setFrom] = useState("");
  const [to, setTo] = useState("");
  const problems = graphProblems(graph);
  const feasibilityWarnings=workflowFeasibilityWarnings(graph);
  const stageName = (id: string) => graph.stages.find(s => s.id === id)?.name ?? id;
  const fromStage = graph.stages.find(s => s.id === from);
  const canAdd = !readOnly && !!fromStage && !fromStage.is_terminal && from !== to &&
    graph.stages.some(s => s.id === to) &&
    !graph.transitions.some(e => e.from_stage_id === from && e.to_stage_id === to);
  function stagePatch(id: string, patch: Partial<ProcessStage>) {
    onChange({
      ...graph,
      stages: graph.stages.map(s => s.id === id ? { ...s, ...patch } :
        patch.is_initial ? { ...s, is_initial: false } : s),
    });
  }
  function edgePatch(edge: ProcessTransition, patch: Partial<ProcessTransition>) {
    onChange({ ...graph, transitions: graph.transitions.map(e => edgeKey(e) === edgeKey(edge) ? { ...e, ...patch } : e) });
  }
  function reorder(index: number, step: number) {
    const next = [...graph.stages];
    const dest = index + step;
    const a = next[index], b = next[dest];
    if (!a || !b) return;
    next[index] = b; next[dest] = a;
    onChange({ ...graph, stages: next });
  }
  return <div className="space-y-5">
    <BoardGraphCanvas graph={graph} onChange={onChange} readOnly={readOnly}/>
    <section className="space-y-3 rounded-lg border bg-card p-4">
      <div className="flex items-center justify-between gap-2">
        <h2 className="font-semibold">Колонки доски ({graph.stages.length}/32)</h2>
        {!readOnly && <Button type="button" variant="outline" disabled={graph.stages.length >= 32} onClick={() =>
          onChange({ ...graph, stages: [...graph.stages, { id: crypto.randomUUID(), name: "Новый этап", is_initial: !graph.stages.length, is_terminal: false, responsible_required: false }] })
        }>Добавить этап</Button>}
      </div>
      {!graph.stages.length && <p className="text-sm text-muted-foreground">Добавьте начальный и завершающий этапы.</p>}
      <div className="grid gap-3 md:grid-cols-2 xl:grid-cols-3">
        {graph.stages.map((s, i) => <fieldset disabled={readOnly} key={s.id} className="min-w-0 space-y-3 rounded-md border bg-background p-3">
          <legend className="px-1 text-xs text-muted-foreground">Этап {i + 1}</legend>
          <Input aria-label={"Название этапа " + (i + 1)} value={s.name} maxLength={120} onChange={e => stagePatch(s.id, { name: e.target.value })}/>
          <div className="flex flex-wrap gap-3 text-sm">
            <label className="flex items-center gap-1.5"><input type="checkbox" checked={s.is_initial} onChange={e => stagePatch(s.id, { is_initial: e.target.checked, is_terminal: e.target.checked ? false : s.is_terminal })}/>Начальный</label>
            <label className="flex items-center gap-1.5"><input type="checkbox" checked={s.is_terminal} onChange={e => stagePatch(s.id, { is_terminal: e.target.checked, is_initial: e.target.checked ? false : s.is_initial, responsible_required: e.target.checked ? false : (s.responsible_required??false) })}/>Завершающий</label>
            <label className="flex items-center gap-1.5"><input type="checkbox" checked={s.responsible_required===true} disabled={readOnly||s.is_terminal} onChange={e=>stagePatch(s.id,{responsible_required:e.target.checked})}/>Ответственные обязательны</label>
          </div>
          {!readOnly && <div className="flex gap-2">
            <Button type="button" size="sm" variant="outline" disabled={i === 0} onClick={() => reorder(i, -1)} aria-label={"Поднять этап " + (i+1)}>↑</Button>
            <Button type="button" size="sm" variant="outline" disabled={i === graph.stages.length - 1} onClick={() => reorder(i, 1)} aria-label={"Опустить этап " + (i+1)}>↓</Button>
            <Button type="button" size="sm" variant="ghost" onClick={() => onChange(removeProcessStage(graph, s.id))}>Удалить этап</Button>
          </div>}
        </fieldset>)}
      </div>
    </section>
    <section className="space-y-3 rounded-lg border bg-card p-4">
      <h2 className="font-semibold">Переходы ({graph.transitions.length})</h2>
      {!readOnly && <div className="flex flex-wrap items-end gap-3">
        <label className="min-w-40 flex-1 text-sm">Откуда
          <select className="mt-1 block w-full rounded-md border bg-background p-2" value={from} onChange={e => setFrom(e.target.value)}>
            <option value="">Выберите этап</option>{graph.stages.filter(s => !s.is_terminal).map(s => <option key={s.id} value={s.id}>{s.name}</option>)}
          </select>
        </label>
        <label className="min-w-40 flex-1 text-sm">Куда
          <select className="mt-1 block w-full rounded-md border bg-background p-2" value={to} onChange={e => setTo(e.target.value)}>
            <option value="">Выберите этап</option>{graph.stages.filter(s => s.id !== from).map(s => <option key={s.id} value={s.id}>{s.name}</option>)}
          </select>
        </label>
        <Button type="button" variant="outline" disabled={!canAdd} onClick={() => onChange({ ...graph, transitions: [...graph.transitions, {
          from_stage_id: from, to_stage_id: to, require_description: false, require_participant: false, require_confirmation: false, allowed_roles: [], completion_mode: "none", completion_count: null,
        }] })}>Добавить переход</Button>
      </div>}
      {!graph.transitions.length && <p className="text-sm text-muted-foreground">Переходы ещё не настроены.</p>}
      {graph.transitions.map(edge => {
        const choices = [...roles, ...edge.allowed_roles.filter(slug => !roles.some(r => r.slug === slug)).map(slug => ({slug, name: slug + " (недоступная роль)"}))];
        return <fieldset key={edgeKey(edge)} disabled={readOnly} className="space-y-3 rounded-md border bg-background p-3">
          <legend className="max-w-full break-words px-1 text-sm font-medium">{stageName(edge.from_stage_id)} → {stageName(edge.to_stage_id)}</legend>
          <div className="flex flex-wrap gap-3 text-sm">
            <label className="flex items-center gap-1.5"><input type="checkbox" checked={edge.require_description} onChange={e => edgePatch(edge, {require_description:e.target.checked})}/>Описание заполнено</label>
            <label className="flex items-center gap-1.5"><input type="checkbox" checked={edge.require_participant} onChange={e => edgePatch(edge, {require_participant:e.target.checked})}/>Активный участник</label>
            <label className="flex items-center gap-1.5"><input type="checkbox" checked={edge.require_confirmation} onChange={e => edgePatch(edge, {require_confirmation:e.target.checked})}/>Подтверждение</label>
          </div>
          <label className="block text-sm">Условие завершения ответственными
            <select className="mt-1 block w-full rounded-md border bg-background p-2" value={edge.completion_mode??"none"} onChange={e=>{const mode=e.target.value as NonNullable<ProcessTransition["completion_mode"]>;edgePatch(edge,{completion_mode:mode,completion_count:mode==="count"?1:null});}}>
              <option value="none">Без подтверждений ответственных</option><option value="one">Один ответственный</option><option value="all">Все ответственные</option><option value="count">Заданное количество</option>
            </select>
          </label>
          {edge.completion_mode==="count"&&<label className="block text-sm">Необходимое количество подтверждений<Input type="number" min={1} max={100} step={1} value={edge.completion_count??""} onChange={e=>edgePatch(edge,{completion_count:e.target.value===""?null:Number(e.target.value)})}/></label>}
          {edge.completion_mode&&edge.completion_mode!=="none"&&<p className="text-xs text-muted-foreground">Подтверждения и право выполнять переход независимы. Изменение состава ответственных или содержания заявки сбрасывает текущие подтверждения.</p>}
          {!!graph.fields?.length&&<div className="space-y-1">
            <p className="text-sm font-medium">Обязательные поля для перехода</p>
            {graph.fields.map(f=><label key={f.key} className="flex gap-2 text-sm"><input type="checkbox" checked={(edge.required_field_keys??[]).includes(f.key)} onChange={e=>edgePatch(edge,{required_field_keys:e.target.checked?[...(edge.required_field_keys??[]),f.key]:(edge.required_field_keys??[]).filter(k=>k!==f.key)})}/>{f.label}</label>)}
          </div>}
          <TransitionConditionGroupsEditor fields={graph.fields??[]} edge={edge} readOnly={readOnly} onChange={patch=>edgePatch(edge,patch)}/>
          <div className="space-y-1">
            <p className="text-sm font-medium">Разрешённые роли</p>
            <div className="flex flex-wrap gap-3 text-sm">{choices.map(role => <label key={role.slug} className="flex items-center gap-1.5">
              <input type="checkbox" checked={edge.allowed_roles.includes(role.slug)} onChange={e => edgePatch(edge, {allowed_roles:e.target.checked ? [...edge.allowed_roles, role.slug] : edge.allowed_roles.filter(slug => slug !== role.slug)})}/>{role.name}
            </label>)}</div>
            {!choices.length && <p className="text-sm text-muted-foreground">Создайте пользовательскую роль в блоке «Роли для переходов» выше.</p>}
            {!edge.allowed_roles.length && <p className="text-sm text-muted-foreground">Без назначенных ролей переход запрещён всем.</p>}
          </div>
          {!readOnly && <Button type="button" size="sm" variant="ghost" onClick={() => onChange({...graph,transitions:graph.transitions.filter(e => edgeKey(e) !== edgeKey(edge))})}>Удалить переход</Button>}
        </fieldset>;
      })}
    </section>
    <section aria-label="Проверка графа" className="rounded-lg border bg-card p-4 text-sm">
      <h2 className="mb-2 font-semibold">Проверка структуры</h2>
      {problems.length ? <ul className="list-disc space-y-1 pl-5 text-muted-foreground">{problems.map(p => <li key={p}>{p}</li>)}</ul> : <p>Структура корректна. Сервер повторно проверит граф при публикации.</p>}
      {feasibilityWarnings.length>0&&<div className="mt-3 space-y-1"><p className="font-medium">Предупреждения о достижимости (не заменяют проверку прав и нагрузки)</p>{feasibilityWarnings.map(w=><p key={w} className="text-muted-foreground">{w}</p>)}</div>}
      {graph.transitions.some(e => !e.allowed_roles.length) && <p className="mt-2 text-muted-foreground">Некоторые переходы пока недоступны ни одной роли.</p>}
    </section>
  </div>;
}
