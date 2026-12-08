import { Button } from "@/components/ui/button";
import type {RequestDetail,CompletionOption} from "@/lib/api/requests";

export function TransitionCompletion({value,disabled,onApproval}:{value:RequestDetail;disabled:boolean;onApproval:(stage:string,approved:boolean)=>void}){
 const options=new Map<string,CompletionOption>();
 for(const t of value.transitions)if(t.completion&&t.completion.mode!=="none")options.set(t.to_stage_id,{to_stage_id:t.to_stage_id,name:t.name,completion:t.completion});
 for(const t of value.completion_options??[])options.set(t.to_stage_id,t);
 if(!options.size||value.terminal)return null;
 return <section className="space-y-2 rounded-md border p-3" aria-label="Подтверждения ответственных">
  <h4 className="font-medium">Подтверждения ответственных</h4>
  <p className="text-xs text-muted-foreground">Подтверждение относится к выбранному переходу и не перемещает заявку автоматически.</p>
  {[...options.values()].map(({to_stage_id,name,completion:c})=><div key={to_stage_id} className="space-y-2 rounded-md border p-2">
   <p className="text-sm font-medium">{name}</p>
   <p className="text-sm">Подтверждено: {c.confirmed} / {c.required}. Ответственных: {c.responsible_count}.</p>
   {c.required>c.responsible_count&&<p role="status" className="text-sm">Недостаточно назначенных ответственных.</p>}
   <p className="text-xs text-muted-foreground">{c.ready?"Условие подтверждений выполнено.":"Ожидаются подтверждения."}</p>
   {c.can_approve&&<Button type="button" variant="outline" disabled={disabled} onClick={()=>onApproval(to_stage_id,!c.my_approved)}>{c.my_approved?"Отозвать моё подтверждение":"Подтвердить выполнение"}</Button>}
  </div>)}
 </section>;
}
