import {Button} from "@/components/ui/button";
import {Input} from "@/components/ui/input";
import {conditionOperators,fieldConditionProblems,transitionConditionProblems,transitionFeasibility,type ProcessTransition,type FieldCondition,type FieldConditionOp,type FieldDefinition} from "@/lib/api/processes";

const labels:Record<FieldConditionOp,string>={present:"Заполнено",absent:"Не заполнено",eq:"Равно",neq:"Не равно",gt:"Больше / позже",gte:"Не меньше / не раньше",lt:"Меньше / раньше",lte:"Не больше / не позже",between:"В диапазоне (включительно)",contains:"Содержит",in:"Входит в набор"};
function initial(field:FieldDefinition,op:FieldConditionOp):FieldCondition{
 const base={field_key:field.key,op};
 if(op==="present"||op==="absent")return base;
 if(op==="in")return {...base,value:[]};
 const value=field.kind==="boolean"?false:field.kind==="select"?field.options[0]?.id??"":field.kind==="integer"||field.kind==="decimal"?"0":"";
 return op==="between"?{...base,value,upper:typeof value==="string"?value:""}:{...base,value};
}
export function FieldConditionsEditor({fields,conditions,readOnly,onChange,title="Условия значений полей",maxConditions=50}:{fields:FieldDefinition[];conditions:FieldCondition[];readOnly:boolean;onChange:(conditions:FieldCondition[])=>void;title?:string;maxConditions?:number}){
 function patch(i:number,next:FieldCondition){onChange(conditions.map((c,j)=>i===j?next:c));}
 return <div className="space-y-2 rounded-md border p-3">
  <p className="text-sm font-medium">{title}</p>
  <p className="text-xs text-muted-foreground">Все условия должны выполняться одновременно (И). Пустое поле не удовлетворяет сравнению, кроме проверки «Не заполнено». Сравнение текста учитывает регистр.</p>
  {conditions.map((c,i)=>{
   const f=fields.find(x=>x.key===c.field_key);
   return <div key={i} className="space-y-2 rounded-md border p-2">
    <label className="block text-sm">Поле условия {i+1}<select className="mt-1 block w-full rounded-md border bg-background p-2" value={c.field_key} disabled={readOnly} onChange={e=>{const next=fields.find(x=>x.key===e.target.value);if(next)patch(i,initial(next,"present"));}}>
     {!f&&<option value={c.field_key}>Недоступное поле</option>}{fields.map(x=><option key={x.key} value={x.key}>{x.label}</option>)}
    </select></label>
    {f&&<>
     <label className="block text-sm">Операция условия {i+1}<select className="mt-1 block w-full rounded-md border bg-background p-2" value={c.op} disabled={readOnly} onChange={e=>patch(i,initial(f,e.target.value as FieldConditionOp))}>
      {!conditionOperators(f.kind).includes(c.op)&&<option value={c.op}>Недопустимая операция</option>}
      {conditionOperators(f.kind).map(op=><option key={op} value={op}>{labels[op]}</option>)}
     </select></label>
     {c.op!=="present"&&c.op!=="absent"&&(c.op==="in"?
      <div className="space-y-1"><p className="text-sm">Допустимые варианты</p>{f.options.map(o=><label key={o.id} className="flex items-center gap-2 text-sm"><input type="checkbox" disabled={readOnly} checked={Array.isArray(c.value)&&c.value.includes(o.id)} onChange={e=>{const values=Array.isArray(c.value)?c.value:[];patch(i,{...c,value:e.target.checked?[...values,o.id]:values.filter(v=>v!==o.id)});}}/>{o.label}</label>)}</div>:
      f.kind==="boolean"?<label className="block text-sm">Значение условия {i+1}<select className="mt-1 block w-full rounded-md border bg-background p-2" disabled={readOnly} value={c.value===true?"true":"false"} onChange={e=>patch(i,{...c,value:e.target.value==="true"})}><option value="true">Да</option><option value="false">Нет</option></select></label>:
      f.kind==="select"?<label className="block text-sm">Значение условия {i+1}<select className="mt-1 block w-full rounded-md border bg-background p-2" disabled={readOnly} value={typeof c.value==="string"?c.value:""} onChange={e=>patch(i,{...c,value:e.target.value})}><option value="">Выберите значение</option>{f.options.map(o=><option key={o.id} value={o.id}>{o.label}</option>)}</select></label>:
      <label className="block text-sm">{c.op==="between"?"Нижняя граница":"Значение условия "+(i+1)}{f.kind==="multiline"?<textarea className="mt-1 block w-full rounded-md border bg-background p-2" maxLength={10000} disabled={readOnly} value={typeof c.value==="string"?c.value:""} onChange={e=>patch(i,{...c,value:e.target.value})}/>:<Input disabled={readOnly} type={f.kind==="date"?"date":"text"} inputMode={f.kind==="integer"?"numeric":f.kind==="decimal"?"decimal":undefined} value={typeof c.value==="string"?c.value:""} onChange={e=>patch(i,{...c,value:e.target.value})}/>}</label>)}
     {c.op==="between"&&<label className="block text-sm">Верхняя граница<Input disabled={readOnly} type={f.kind==="date"?"date":"text"} inputMode={f.kind==="integer"?"numeric":f.kind==="decimal"?"decimal":undefined} value={c.upper??""} onChange={e=>patch(i,{...c,upper:e.target.value})}/></label>}
    </>}
    {!readOnly&&<Button type="button" size="sm" variant="ghost" onClick={()=>onChange(conditions.filter((_,j)=>i!==j))}>Удалить условие</Button>}
   </div>;
  })}
  {fieldConditionProblems(conditions,fields).map(issue=><p key={issue} role="alert" className="text-sm text-destructive">{issue}</p>)}
  {!readOnly&&<Button type="button" variant="outline" disabled={!fields.length||conditions.length>=maxConditions} onClick={()=>{const f=fields[0];if(f)onChange([...conditions,initial(f,"present")]);}}>Добавить условие</Button>}
 </div>;
}

export function TransitionConditionGroupsEditor({edge,fields,readOnly,onChange}:{edge:ProcessTransition;fields:FieldDefinition[];readOnly:boolean;onChange:(patch:Partial<ProcessTransition>)=>void}){
 const common=edge.field_conditions??[],groups=edge.field_condition_groups??[];
 const total=common.length+groups.reduce((n,g)=>n+g.length,0);
 const feasibility=transitionFeasibility(edge,fields);
 const update=(i:number,conditions:FieldCondition[])=>onChange({field_condition_groups:groups.map((g,j)=>i===j?conditions:g)});
 return <div className="space-y-3">
  <FieldConditionsEditor title="Общие условия (И)" fields={fields} conditions={common} readOnly={readOnly} maxConditions={common.length+50-total} onChange={field_conditions=>onChange({field_conditions})}/>
  <div className="space-y-3 rounded-md border p-3">
   <p className="text-sm font-medium">Альтернативные группы (ИЛИ)</p>
   <p className="text-xs text-muted-foreground">Общие условия и хотя бы одна группа должны выполняться. Внутри группы — И. Без групп действуют только общие условия. ({total}/50 условий)</p>
   {groups.map((group,i)=><div key={i} className="space-y-2">
    {i>0&&<p className="text-center text-xs font-medium">ИЛИ</p>}
    <FieldConditionsEditor title={"Группа "+(i+1)+" (И)"} fields={fields} conditions={group} readOnly={readOnly} maxConditions={group.length+50-total} onChange={next=>update(i,next)}/>
    {(feasibility.alternatives[i]??[]).map(issue=><p key={issue} className="text-sm text-muted-foreground">Предупреждение: {issue}</p>)}
    {!readOnly&&<Button type="button" variant="ghost" size="sm" onClick={()=>{if(window.confirm("Удаление альтернативной группы меняет условия перехода. Продолжить?"))onChange({field_condition_groups:groups.filter((_,j)=>i!==j)});}}>Удалить группу {i+1}</Button>}
   </div>)}
   {!readOnly&&<Button type="button" variant="outline" disabled={!fields.length||groups.length>=10||total>=50} onClick={()=>{const f=fields[0];if(f)onChange({field_condition_groups:[...groups,[initial(f,"present")]]});}}>Добавить альтернативную группу</Button>}
  </div>
  {transitionConditionProblems(edge,fields).map(issue=><p key={issue} role="alert" className="text-sm text-destructive">{issue}</p>)}
  {feasibility.shared.map(issue=><p key={issue} className="text-sm text-muted-foreground">Предупреждение: {issue}</p>)}
  {feasibility.impossible&&<p className="text-sm text-destructive">Обнаружено противоречие: переход невозможно выполнить при текущих условиях.</p>}
 </div>;
}
