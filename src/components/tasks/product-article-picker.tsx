import {useEffect,useId,useState,type RefObject} from "react";
import {Loader2} from "lucide-react";
import {Input} from "@/components/ui/input";
import {searchCatalogProducts,type CatalogProductSuggestion} from "@/lib/api";

/** Keep SKU characters only, including Cyrillic. Selection requires a real catalog row. */
export function sanitizeProductArticle(value:string):string {
 return Array.from(value.normalize("NFKC"))
  .filter(char=>/^[\p{L}\p{N}._/\- ]$/u.test(char))
  .join("").replace(/ {2,}/g," ").trimStart().slice(0,100);
}

export function ProductArticlePicker({
 value,selected,onChange,onSelect,inputRef,disabled=false,invalid=false,describedBy,
}:{
 value:string;
 selected:CatalogProductSuggestion|null;
 onChange:(value:string)=>void;
 onSelect:(product:CatalogProductSuggestion)=>void;
 inputRef:RefObject<HTMLInputElement|null>;
 disabled?:boolean;invalid?:boolean;describedBy?:string;
}){
 const listId=useId();
 const [expanded,setExpanded]=useState(false);
 const [results,setResults]=useState<CatalogProductSuggestion[]>([]);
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
   void searchCatalogProducts(query)
    .then(items=>{if(active){setResults(items);setHighlighted(0);}})
    .catch(err=>{if(active){setResults([]);
     setError(err instanceof Error?err.message:"Не удалось найти товары");}})
    .finally(()=>{if(active)setLoading(false)});
  },query?250:0);
  return ()=>{active=false;window.clearTimeout(timer)};
 },[value,selected?.id,disabled,expanded]);

 const shown=expanded&&!disabled;
 const choose=(product:CatalogProductSuggestion)=>{
  onSelect(product);setExpanded(false);setResults([]);setError(null);
 };
 return <div className="relative" onBlur={event=>{
  if(!event.currentTarget.contains(event.relatedTarget as Node))setExpanded(false);
 }}>
  <Input ref={inputRef} id="ld" required role="combobox"
   autoComplete="off" spellCheck={false}
   aria-autocomplete="list" aria-controls={shown?listId:undefined}
   aria-expanded={shown}
   aria-activedescendant={shown&&results[highlighted]?listId+"-"+highlighted:undefined}
   aria-invalid={invalid} aria-describedby={describedBy}
   placeholder="Начните вводить артикул" maxLength={100}
   value={value} disabled={disabled}
   onFocus={()=>setExpanded(true)}
   onClick={()=>setExpanded(true)}
   onChange={e=>{onChange(sanitizeProductArticle(e.target.value));setExpanded(true)}}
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
  {shown&&<div id={listId} role="listbox" aria-label="Подсказки артикулов"
    className="absolute left-0 right-0 top-full z-[80] mt-1 max-h-60 overflow-y-auto rounded-lg border bg-popover p-1 text-popover-foreground shadow-lg">
   {loading?<div className="flex items-center gap-2 px-3 py-2 text-xs text-muted-foreground" role="status">
     <Loader2 className="size-3.5 animate-spin"/>{value.trim()?"Ищем товары…":"Загружаем каталог…"}
    </div>:error?<p role="status" className="px-3 py-2 text-xs text-destructive">{error}</p>
    :results.length===0?<p role="status" className="px-3 py-2 text-xs text-muted-foreground">
      {value.trim()?"Артикул не найден в каталоге":"В каталоге нет доступных товаров"}
     </p>
    :results.map((item,index)=><button type="button" role="option"
      id={listId+"-"+index} aria-selected={index===highlighted}
      key={item.id} onMouseDown={e=>e.preventDefault()}
      onClick={()=>choose(item)}
      onMouseEnter={()=>setHighlighted(index)}
      className={"flex w-full items-center justify-between gap-2 rounded-md px-3 py-2 text-left text-sm hover:bg-accent "+(index===highlighted?"bg-accent":"")}>
      <span className="min-w-0 truncate font-medium">{item.article}</span>
      <span className="shrink-0 text-[11px] text-muted-foreground">
       {item.category}
      </span>
     </button>)}
  </div>}
 </div>;
}
