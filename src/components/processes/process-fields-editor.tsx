import {Button} from "@/components/ui/button";
import {Input} from "@/components/ui/input";
import {fieldKinds,fieldProblems,type FieldDefinition,type FieldKind,type EditorRole,type ProcessStage} from "@/lib/api/processes";
const labels:Record<FieldKind,string>={text:"Короткий текст",multiline:"Длинный текст",integer:"Целое число",decimal:"Десятичное число",boolean:"Да / нет",date:"Дата",select:"Выбор из списка"};
const newKey=(prefix:string)=>prefix+"_"+crypto.randomUUID().replaceAll("-","");
export function ProcessFieldsEditor({fields,stages,readOnly,onChange}:{fields:FieldDefinition[];roles:EditorRole[];stages:ProcessStage[];readOnly:boolean;onChange:(next:FieldDefinition[])=>void}){
 function patch(key:string,changes:Partial<FieldDefinition>){onChange(fields.map(f=>f.key===key?{...f,...changes}:f));}
 function move(i:number,step:number){const next=[...fields],a=next[i],b=next[i+step];if(a&&b){next[i]=b;next[i+step]=a;onChange(next);}}
 return <section className="space-y-3 rounded-lg border bg-card p-4">
  <div className="flex items-center justify-between"><h2 className="font-semibold">Пользовательские поля ({fields.length}/100)</h2>{!readOnly&&<Button type="button" variant="outline" disabled={fields.length>=100} onClick={()=>onChange([...fields,{key:newKey("field"),label:"Новое поле",kind:"text",options:[],view_roles:[],edit_roles:[]}])}>Добавить поле</Button>}</div>
  <p className="text-sm text-muted-foreground">Поля настраиваются для заявок этой доски. Для ранее созданных заявок сохранена их исходная форма. Доступ к ним задаётся персонально в настройках доски. На завершающем этапе редактирование недоступно.</p>
  {fields.map((f,i)=>{
   return <fieldset key={f.key} disabled={readOnly} className="space-y-3 rounded-md border p-3">
    <legend className="text-sm font-medium">Поле {i+1}</legend>
    <label className="block text-sm">Название поля<Input maxLength={120} value={f.label} onChange={e=>patch(f.key,{label:e.target.value})}/></label>
    <p className="break-all text-xs text-muted-foreground">Ключ: {f.key}</p>
    <div className="space-y-2 rounded-md border p-3">
     <p className="text-sm font-medium">Базовая компоновка формы</p>
     <p className="text-xs text-muted-foreground">Используется, пока для этой формы не включён отдельный конструктор вкладок и секций. Подсказка действует в обоих режимах.</p>
     <label className="block text-sm">Секция карточки<Input maxLength={120} value={f.detail_section??""} onChange={e=>patch(f.key,{detail_section:e.target.value})} placeholder="Общие поля"/></label>
     <label className="flex items-center gap-2 text-sm"><input type="checkbox" checked={f.create_section==null} onChange={e=>patch(f.key,{create_section:e.target.checked?null:(f.detail_section??"")})}/>Наследовать секцию для создания</label>
     {f.create_section!=null&&<label className="block text-sm">Секция при создании<Input maxLength={120} value={f.create_section} onChange={e=>patch(f.key,{create_section:e.target.value})} placeholder="Общие поля"/></label>}
     <label className="block text-sm">Порядок при создании<Input type="number" min={0} max={9999} step={1} value={f.create_position??""} onChange={e=>patch(f.key,{create_position:e.target.value===""?null:Number(e.target.value)})} placeholder="Наследовать общий порядок"/></label>
     <label className="block text-sm">Подсказка к полю<textarea className="mt-1 block w-full rounded-md border bg-background p-2" maxLength={1000} value={f.help_text??""} onChange={e=>patch(f.key,{help_text:e.target.value})}/></label>
    </div>
    <label className="flex items-center gap-2 text-sm"><input type="checkbox" checked={f.required_at_create===true} onChange={e=>patch(f.key,{required_at_create:e.target.checked})}/>Обязательно при создании заявки</label>
    <label className="block text-sm">Тип поля<select className="mt-1 block w-full rounded-md border bg-background p-2" value={f.kind} onChange={e=>patch(f.key,{kind:e.target.value as FieldKind,options:e.target.value===f.kind?f.options:[]})}>{fieldKinds.map(k=><option key={k} value={k}>{labels[k]}</option>)}</select></label>
    {f.kind==="select"&&<div className="space-y-2"><p className="text-sm font-medium">Варианты выбора</p>{f.options.map((o,j)=><div key={o.id} className="flex gap-2"><Input aria-label={"Название варианта "+(j+1)} value={o.label} maxLength={120} onChange={e=>patch(f.key,{options:f.options.map(x=>x.id===o.id?{...x,label:e.target.value}:x)})}/>{!readOnly&&<Button type="button" variant="ghost" onClick={()=>patch(f.key,{options:f.options.filter(x=>x.id!==o.id)})}>Удалить вариант</Button>}</div>)}{!readOnly&&<Button type="button" variant="outline" disabled={f.options.length>=100} onClick={()=>patch(f.key,{options:[...f.options,{id:newKey("option"),label:"Новый вариант"}]})}>Добавить вариант</Button>}</div>}
    {!readOnly&&<div className="flex gap-2"><Button type="button" size="sm" variant="outline" disabled={i===0} onClick={()=>move(i,-1)}>Выше</Button><Button type="button" size="sm" variant="outline" disabled={i===fields.length-1} onClick={()=>move(i,1)}>Ниже</Button><Button type="button" size="sm" variant="ghost" onClick={()=>onChange(fields.filter(x=>x.key!==f.key))}>Удалить поле</Button></div>}
   </fieldset>;
  })}
  {fieldProblems(fields,stages).map(error=><p key={error} role="alert" className="text-sm text-destructive">{error}</p>)}
 </section>;
}
