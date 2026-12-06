import type { RefObject } from "react";
import { CatalogPicker } from "@/components/catalog-picker";
import {searchCatalogProducts,type CatalogProductSuggestion} from "@/lib/api";

/** Keep SKU characters only, including Cyrillic. Selection requires a real catalog row. */
export function sanitizeProductArticle(value:string):string {
 return Array.from(value.normalize("NFKC"))
  .filter(char=>/^[\p{L}\p{N}._/\- ]$/u.test(char))
  .join("").replace(/ {2,}/g," ").trimStart().slice(0,100);
}

export function ProductArticlePicker({
 value,onChange,onSelect,inputRef,disabled=false,invalid=false,describedBy,
}:{
 value:string;
 selected:CatalogProductSuggestion|null;
 onChange:(value:string)=>void;
 onSelect:(product:CatalogProductSuggestion)=>void;
 inputRef:RefObject<HTMLInputElement|null>;
 disabled?:boolean;invalid?:boolean;describedBy?:string;
}){
 return <CatalogPicker id="ld" value={value} inputRef={inputRef} disabled={disabled}
   invalid={invalid} {...(describedBy !== undefined ? { describedBy } : {})} placeholder="Начните вводить артикул"
   emptyMessage="В каталоге нет доступных товаров" maxLength={100} search={searchCatalogProducts} itemKey={item=>item.id}
   label={item=>item.article} detail={item=>item.category}
   onChange={text=>onChange(sanitizeProductArticle(text))} onSelect={onSelect}/>;
}
