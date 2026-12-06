import {useEffect,useId,useState,type RefObject} from "react";
import {Loader2} from "lucide-react";
import {Input} from "@/components/ui/input";

interface PickerProps<T> {
 id:string; value:string; placeholder:string; maxLength:number;
 emptyMessage?:string;
 search:(query:string)=>Promise<T[]>;
 itemKey:(item:T)=>string; label:(item:T)=>string; detail:(item:T)=>string;
 onChange:(value:string)=>void; onSelect:(item:T)=>void;
 inputRef?:RefObject<HTMLInputElement|null>;
 disabled?:boolean; invalid?:boolean; describedBy?:string;
}

export function CatalogPicker<T>({
 id,value,placeholder,maxLength,search,itemKey,label,detail,onChange,onSelect,
 inputRef,disabled=false,invalid=false,describedBy,emptyMessage="Справочник пуст",
}:PickerProps<T>){
 const listId=useId();
 const [expanded,setExpanded]=useState(false);
 const [results,setResults]=useState<T[]>([]);
 const [loading,setLoading]=useState(false);
 const [error,setError]=useState<string|null>(null);
 const [highlighted,setHighlighted]=useState(0);

 useEffect(()=>{
  if(disabled||!expanded){
   setResults([]);setLoading(false);setError(null);return;
  }
  let active=true;
  setLoading(true);setError(null);setResults([]);setHighlighted(0);
  const query=value.trim();
  const timer=window.setTimeout(()=>{
   void search(query)
    .then(items=>{if(active){setResults(items);setHighlighted(0);}})
    .catch(err=>{if(active){setResults([]);
     setError(err instanceof Error?err.message:"Не удалось загрузить подсказки");}})
    .finally(()=>{if(active)setLoading(false)});
  },query?250:0);
  return ()=>{active=false;window.clearTimeout(timer)};
 },[value,search,disabled,expanded]);

 const shown=expanded&&!disabled;
 const choose=(item:T)=>{
  onSelect(item);setExpanded(false);setResults([]);setError(null);
 };
 return <div className="relative" onBlur={event=>{
  if(!event.currentTarget.contains(event.relatedTarget as Node))setExpanded(false);
 }}>
  <Input ref={inputRef} id={id} required role="combobox"
   autoComplete="off" spellCheck={false}
   aria-autocomplete="list" aria-controls={shown?listId:undefined}
   aria-expanded={shown}
   aria-activedescendant={shown&&results[highlighted]?listId+"-"+highlighted:undefined}
   aria-invalid={invalid} aria-describedby={describedBy}
   placeholder={placeholder} maxLength={maxLength}
   value={value} disabled={disabled}
   onFocus={()=>setExpanded(true)}
   onClick={()=>setExpanded(true)}
   onChange={e=>{onChange(e.target.value);setExpanded(true)}}
   onKeyDown={e=>{
    if(e.key==="Escape"){setExpanded(false);return}
    if(e.key==="ArrowDown"&&shown&&results.length){
     e.preventDefault();setHighlighted(i=>(i+1)%results.length);
    }else if(e.key==="ArrowUp"&&shown&&results.length){
     e.preventDefault();setHighlighted(i=>(i-1+results.length)%results.length);
    }else if(e.key==="Enter"&&shown&&results[highlighted]){
     e.preventDefault();choose(results[highlighted]!);
    }
   }}/>
  {shown&&<div id={listId} role="listbox" aria-label={placeholder}
    className="absolute left-0 right-0 top-full z-[80] mt-1 max-h-60 overflow-y-auto rounded-lg border bg-popover p-1 text-popover-foreground shadow-lg">
   {loading?<div className="flex items-center gap-2 px-3 py-2 text-xs text-muted-foreground" role="status">
     <Loader2 className="size-3.5 animate-spin"/>{value.trim()?"Поиск…":"Загружаем каталог…"}
    </div>:error?<p role="status" className="px-3 py-2 text-xs text-destructive">{error}</p>
    :results.length===0?<p role="status" className="px-3 py-2 text-xs text-muted-foreground">
      {value.trim()?"Совпадений нет":emptyMessage}
     </p>
    :results.map((item,index)=><button type="button" role="option"
      id={listId+"-"+index} aria-selected={index===highlighted}
      key={itemKey(item)} onMouseDown={e=>e.preventDefault()}
      onClick={()=>choose(item)}
      onMouseEnter={()=>setHighlighted(index)}
      className={"flex w-full items-center justify-between gap-2 rounded-md px-3 py-2 text-left text-sm hover:bg-accent "+(index===highlighted?"bg-accent":"")}>
      <span className="min-w-0 truncate font-medium">{label(item)}</span>
      <span className="shrink-0 text-[11px] text-muted-foreground">
       {detail(item)}
      </span>
     </button>)}
  </div>}
 </div>;
}
