import {requestAccessRefresh} from "@/lib/request-access-refresh";
import { useRef, useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { Button } from "@/components/ui/button";
import { LoadingState, ErrorState } from "@/components/common";
import { boardMoveChoices, getBoardMoveOptions, moveBoardCard, type BoardMoveSource } from "@/lib/api/canonical-boards";
import { handoffBoardCardMany } from "@/lib/api/wip";
import { getRequest,listHandoffCandidates,blockedReason } from "@/lib/api/requests";
import { ResponsiblePicker,type ResponsibleChoice } from "@/components/requests/responsible-picker";

type Props={userId:string;source:BoardMoveSource;title:string;target:string|null;wipEnabled?:boolean;onClose:()=>void;onRefresh:(notice:string)=>void};
export function BoardCardMove({userId,source,title,target,wipEnabled=false,onClose,onRefresh}:Props){
  const [selected,setSelected]=useState("");
  const [selectionAccess,setSelectionAccess]=useState<string|null>(null);
  const [confirmed,setConfirmed]=useState(false);
  const [busy,setBusy]=useState(false);
  const [uncertain,setUncertain]=useState(false);
  const [error,setError]=useState("");
  const [handoff,setHandoff]=useState(false);
  const [employees,setEmployees]=useState<ResponsibleChoice[]>([]);
  const [offset,setOffset]=useState(0);
  const [override,setOverride]=useState(false);
  const [reason,setReason]=useState("");
  const running=useRef(false);
  const options=useQuery({
    queryKey:["canonical-board-move-options",userId,source.board_id,source.request_id,source.source_column_id,source.revision],
    queryFn:()=>getBoardMoveOptions(source),...requestAccessRefresh,
  });
  const accessRevision=options.data?.access_revision;
  const consistent=typeof accessRevision==="string"&&options.data?.request_id===source.request_id&&options.data?.revision===source.revision&&options.data?.source_column_id===source.source_column_id;
  const choices=options.data&&consistent&&!options.isError&&options.isFetchedAfterMount?boardMoveChoices(options.data,target):[];
  const choice=selectionAccess===accessRevision&&!options.isFetching?choices.find(c=>c.to_stage_id===selected):undefined;
  const selectionStale=!!selected&&selectionAccess!==accessRevision;
  const terminal=choice?.terminal===true;
  const detail=useQuery({queryKey:["canonical-request-detail",userId,source.request_id,source.board_id],queryFn:()=>getRequest(source.request_id,source.board_id),enabled:handoff&&!!choice,...requestAccessRefresh});
  const detailConsistent=detail.data?.revision===source.revision&&detail.data.access_revision===accessRevision&&detail.isFetchedAfterMount&&!detail.isError;
  const canAssign=choice?.can_assign_responsible===true&&detailConsistent&&!detail.isFetching&&detail.data?.can_assign_responsible===true;
  const participants=useQuery({queryKey:["canonical-handoff-candidates",userId,source.request_id,source.revision,accessRevision??null,selected,offset,source.board_id],queryFn:()=>listHandoffCandidates(source.request_id,selected,offset,source.board_id),enabled:handoff&&!!choice&&!terminal&&canAssign,...requestAccessRefresh});
  const participantConsistent=participants.data?.revision===source.revision&&participants.data.access_revision===accessRevision&&participants.isFetchedAfterMount&&!participants.isError;
  const candidates=(participantConsistent?participants.data:undefined)?.items.filter(p=>p.assigned&&p.can_be_responsible===true)??[];
  const required=choice?.responsible_required===true;
  const nextEmployees=terminal?[]:employees;
  const canOverride=choice?.can_override_wip===true;
  const useOverride=canOverride&&override;
  const handoffLocked=handoff&&!!choice&&(detail.isFetching||!detailConsistent||
    (!terminal&&canAssign&&(participants.isFetching||!participantConsistent||!participants.data?.editable))||
    (nextEmployees.length>0&&(!canAssign||nextEmployees.some(p=>participants.data?.items.some(c=>c.id===p.id&&c.can_be_responsible!==true))))||(override&&!canOverride)||(useOverride&&!reason.trim()));
  const controlsLocked=busy||uncertain||options.isFetching||options.isError||!consistent;
  const locked=controlsLocked||handoffLocked;
  const requiredBlocked=required&&(!handoff||!nextEmployees.length);
  const accessBlocked=handoff?choice?.can_handoff!==true:choice?.can_transition_without_responsibles!==true;
  const capacityBlocked=choice?.wip_capacity_reached===true&&!(handoff&&useOverride&&reason.trim());
  async function submit(){
    if(running.current||locked||requiredBlocked||capacityBlocked||accessBlocked||!choice||choice.blocked_reason||(choice.require_confirmation&&!confirmed))return;
    running.current=true;setBusy(true);setError("");
    try{
      const command={...source,target_column_id:choice.column_id,to_stage_id:choice.to_stage_id,confirmed:choice.require_confirmation&&confirmed};
      const result=handoff?await handoffBoardCardMany(command,nextEmployees.map(p=>p.id),useOverride?reason.trim():null):await moveBoardCard(command);
      if(result.id!==source.request_id||result.stage_id!==choice.to_stage_id)throw new Error("Сервер вернул неожиданный результат.");
      onRefresh("Этап заявки изменён.");
    }catch(e){
      setError(e instanceof Error?e.message:"Не удалось переместить карточку.");
      setUncertain(true);
    }finally{running.current=false;setBusy(false);}
  }
  return <section aria-label="Перемещение карточки" className="space-y-3 rounded-lg border bg-card p-4">
    <h3 className="font-semibold">Переместить{consistent&&!options.isError&&!options.isFetching?": "+title:" заявку"}</h3>
    <p className="text-sm text-muted-foreground">Выберите конкретный этап. Доступ и условия повторно проверяются сервером при сохранении.</p>
    {options.isError?<ErrorState error={options.error} onRetry={()=>options.refetch()}/>:options.isPending||options.isFetching?<LoadingState/>:
      !consistent?<p role="alert">Данные заявки изменились. Обновите доску.</p>:choices.length===0?
        <p className="text-sm text-muted-foreground">Нет разрешённых переходов{target?" в выбранную колонку":""}.</p>:
        <fieldset disabled={controlsLocked} className="space-y-2">
          <legend className="text-sm font-medium">Целевой этап</legend>
          {choices.map(c=><label key={c.to_stage_id} className="flex items-start gap-2 text-sm">
            <input type="radio" name="board-move-stage" checked={!selectionStale&&selected===c.to_stage_id} disabled={!!c.blocked_reason}
              onChange={()=>{setSelectionAccess(accessRevision??null);setSelected(c.to_stage_id);setEmployees([]);setOffset(0);setConfirmed(false);setOverride(false);setReason("");}}/>
            <span>{c.column_name} / {c.name}{c.blocked_reason&&<span className="block text-muted-foreground">{blockedReason(c.blocked_reason)}</span>}</span>
          </label>)}
          {choice?.require_confirmation&&<label className="flex gap-2 text-sm">
            <input type="checkbox" checked={confirmed} onChange={e=>setConfirmed(e.target.checked)}/>Подтверждаю переход на этап «{choice.name}»
          </label>}
        </fieldset>}
    {selectionStale&&!options.isFetching&&!options.isError&&<p role="alert" className="text-sm">Разрешения изменились. Выберите целевой этап заново.</p>}
    {required&&<p className="text-sm">Назначьте хотя бы одного ответственного для перехода.</p>}
    {choice?.wip_capacity_reached===true&&<p role="status" className="text-sm text-muted-foreground">На целевом этапе достигнут лимит WIP. {canOverride?"Для перехода укажите причину превышения.":"Переход сейчас недоступен."}</p>}
    {!options.isFetching&&!!choice&&(wipEnabled||required||choice.can_assign_responsible===true||canOverride)&&<div className="space-y-2 border-t pt-2">
      <label className="flex gap-2 text-sm"><input type="checkbox" checked={handoff} disabled={busy||uncertain} onChange={e=>{setHandoff(e.target.checked);setEmployees([]);setOffset(0);setOverride(false);setReason("");}}/>Передать ответственность или запросить превышение WIP</label>
      {handoff&&<>
        {detail.isError?<ErrorState error={detail.error} onRetry={()=>detail.refetch()}/>:detail.isPending||detail.isFetching?<LoadingState/>:!detailConsistent?<p role="alert">Карточка устарела. Обновите доску.</p>:null}
        {terminal&&<p className="text-sm text-muted-foreground">Завершающий этап: ответственность будет снята.</p>}
        {!terminal&&canAssign&&(participants.isError?<ErrorState error={participants.error} onRetry={()=>participants.refetch()}/>:participants.isPending||participants.isFetching||!participants.isFetchedAfterMount?<LoadingState/>:!participantConsistent?<p role="alert">Разрешения изменились. Обновите доску.</p>:<>
          <ResponsiblePicker label="Ответственные на следующем этапе" selected={employees} candidates={candidates} disabled={busy||uncertain||participants.data?.revision!==source.revision} onChange={setEmployees}/>
          <div className="flex gap-2"><Button type="button" variant="outline" disabled={busy||uncertain||offset===0} onClick={()=>setOffset(Math.max(0,offset-50))}>Предыдущие участники</Button><Button type="button" variant="outline" disabled={busy||uncertain||participants.data?.next_offset==null} onClick={()=>{if(participants.data?.next_offset!=null)setOffset(participants.data.next_offset);}}>Следующие участники</Button></div>
        </>)}
        <p className="text-xs text-muted-foreground">Без выбора сотрудников прежняя ответственность снимается. На завершающем этапе ответственные не допускаются.</p>
        {canOverride&&<label className="flex gap-2 text-sm"><input type="checkbox" checked={override} disabled={busy||uncertain} onChange={e=>setOverride(e.target.checked)}/>Запросить превышение WIP (требуется отдельное разрешение)</label>}
        {override&&!canOverride&&<Button type="button" variant="outline" disabled={busy||uncertain} onClick={()=>{setOverride(false);setReason("");}}>Сбросить недоступное превышение WIP</Button>}
        {useOverride&&<label className="block text-sm">Причина превышения<textarea className="mt-1 block w-full rounded-md border bg-background p-2" maxLength={1000} value={reason} disabled={busy||uncertain} onChange={e=>setReason(e.target.value)}/></label>}
      </>}
    </div>}
    {error&&<p role="alert" className="text-sm text-destructive">{error}</p>}
    {uncertain&&<p className="text-sm">Результат операции требует проверки. Обновите доску перед новой попыткой.</p>}
    <div className="flex flex-wrap gap-2">
      <Button type="button" disabled={locked||requiredBlocked||capacityBlocked||accessBlocked||!choice||!!choice.blocked_reason||(choice.require_confirmation&&!confirmed)} onClick={()=>void submit()}>{busy?"Сохранение…":"Переместить"}</Button>
      <Button type="button" variant="outline" disabled={busy} onClick={()=>onRefresh("")}>Обновить доску</Button>
      <Button type="button" variant="outline" disabled={busy||uncertain} onClick={onClose}>Отмена</Button>
    </div>
  </section>;
}
