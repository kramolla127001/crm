import {Button} from "@/components/ui/button";
import {Input} from "@/components/ui/input";
import {conditionOperators,fieldConditionProblems,type FieldCondition,type FieldConditionOp,type FieldDefinition} from "@/lib/api/processes";

const labels:Record<FieldConditionOp,string>={present:"Заполнено",absent:"Не заполнено",eq:"Равно",neq:"Не равно",gt:"Больше / позже",gte:"Не меньше / не раньше",lt:"Меньше / раньше",lte:"Не больше / не позже",between:"В диапазоне (включительно)",contains:"Содержит",in:"Входит в набор"};
function initial(field:FieldDefinition,op:FieldConditionOp):FieldCondition{
 const base={field_key:field.key,op};
 if(op==="present"||op==="absent")return base;
 if(op==="in")return {...base,value:[]};
 const value=field.kind==="boolean"?false:field.kind==="select"?field.options[0]?.id??"":field.kind==="integer"||field.kind==="decimal"?"0":"";
 return op==="between"?{...base,value,upper:typeof value==="string"?value:""}:{...base,value};
}
export function FieldConditionsEditor({fields,conditions,readOnly,onChange}:{fields:FieldDefinition[];conditions:FieldCondition[];readOnly:boolean;onChange:(conditions:FieldCondition[])=>void}){
 function patch(i:number,next:FieldCondition){onChange(conditions.map((c,j)=>i===j?next:c));}
 return <div className="space-y-2 rounded-md border p-3">
  <p className="text-sm font-medium">Условия значений полей</p>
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
  {!readOnly&&<Button type="button" variant="outline" disabled={!fields.length||conditions.length>=50} onClick={()=>{const f=fields[0];if(f)onChange([...conditions,initial(f,"present")]);}}>Добавить условие</Button>}
 </div>;
}
