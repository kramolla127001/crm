import { useRef, useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { Button } from "@/components/ui/button";
import { LoadingState, ErrorState } from "@/components/common";
import { boardMoveChoices, getBoardMoveOptions, moveBoardCard, type BoardMoveSource } from "@/lib/api/canonical-boards";
import { blockedReason } from "@/lib/api/requests";

type Props={userId:string;source:BoardMoveSource;title:string;target:string|null;onClose:()=>void;onRefresh:(notice:string)=>void};
export function BoardCardMove({userId,source,title,target,onClose,onRefresh}:Props){
  const [selected,setSelected]=useState("");
  const [confirmed,setConfirmed]=useState(false);
  const [busy,setBusy]=useState(false);
  const [uncertain,setUncertain]=useState(false);
  const [error,setError]=useState("");
  const running=useRef(false);
  const options=useQuery({
    queryKey:["canonical-board-move-options",userId,source.board_id,source.request_id,source.source_column_id,source.revision],
    queryFn:()=>getBoardMoveOptions(source),retry:false,staleTime:0,gcTime:0,
    refetchOnWindowFocus:false,refetchOnReconnect:false,
  });
  const consistent=options.data?.request_id===source.request_id&&options.data?.revision===source.revision&&options.data?.source_column_id===source.source_column_id;
  const choices=options.data&&consistent?boardMoveChoices(options.data,target):[];
  const choice=choices.find(c=>c.to_stage_id===selected);
  const locked=busy||uncertain||options.isFetching||options.isError||!consistent;
  async function submit(){
    if(running.current||locked||!choice||choice.blocked_reason||(choice.require_confirmation&&!confirmed))return;
    running.current=true;setBusy(true);setError("");
    try{
      const result=await moveBoardCard({...source,target_column_id:choice.column_id,to_stage_id:choice.to_stage_id,confirmed:choice.require_confirmation&&confirmed});
      if(result.id!==source.request_id||result.stage_id!==choice.to_stage_id)throw new Error("Сервер вернул неожиданный результат.");
      onRefresh("Этап заявки изменён.");
    }catch(e){
      setError(e instanceof Error?e.message:"Не удалось переместить карточку.");
      setUncertain(true);
    }finally{running.current=false;setBusy(false);}
  }
  return <section aria-label="Перемещение карточки" className="space-y-3 rounded-lg border bg-card p-4">
    <h3 className="font-semibold">Переместить: {title}</h3>
    <p className="text-sm text-muted-foreground">Выберите конкретный этап. Доступ и условия повторно проверяются сервером при сохранении.</p>
    {options.isError?<ErrorState error={options.error} onRetry={()=>options.refetch()}/>:options.isPending||options.isFetching?<LoadingState/>:
      !consistent?<p role="alert">Данные заявки изменились. Обновите доску.</p>:choices.length===0?
        <p className="text-sm text-muted-foreground">Нет разрешённых переходов{target?" в выбранную колонку":""}.</p>:
        <fieldset disabled={locked} className="space-y-2">
          <legend className="text-sm font-medium">Целевой этап</legend>
          {choices.map(c=><label key={c.to_stage_id} className="flex items-start gap-2 text-sm">
            <input type="radio" name="board-move-stage" checked={selected===c.to_stage_id} disabled={!!c.blocked_reason}
              onChange={()=>{setSelected(c.to_stage_id);setConfirmed(false);}}/>
            <span>{c.column_name} / {c.name}{c.blocked_reason&&<span className="block text-muted-foreground">{blockedReason(c.blocked_reason)}</span>}</span>
          </label>)}
          {choice?.require_confirmation&&<label className="flex gap-2 text-sm">
            <input type="checkbox" checked={confirmed} onChange={e=>setConfirmed(e.target.checked)}/>Подтверждаю переход на этап «{choice.name}»
          </label>}
        </fieldset>}
    {error&&<p role="alert" className="text-sm text-destructive">{error}</p>}
    {uncertain&&<p className="text-sm">Результат операции требует проверки. Обновите доску перед новой попыткой.</p>}
    <div className="flex flex-wrap gap-2">
      <Button type="button" disabled={locked||!choice||!!choice.blocked_reason||(choice.require_confirmation&&!confirmed)} onClick={()=>void submit()}>{busy?"Сохранение…":"Переместить"}</Button>
      <Button type="button" variant="outline" disabled={busy} onClick={()=>onRefresh("")}>Обновить доску</Button>
      <Button type="button" variant="outline" disabled={busy||uncertain} onClick={onClose}>Отмена</Button>
    </div>
  </section>;
}
