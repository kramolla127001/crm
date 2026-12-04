import {RadioGroup,RadioGroupItem} from "@/components/ui/radio-group";
import type {KanbanScrollMode} from "@/lib/kanban-scroll-mode";

export function KanbanScrollSettings({
 mode,onChange,disabled=false,
}:{mode:KanbanScrollMode;onChange:(mode:KanbanScrollMode)=>void;disabled?:boolean}){
 return <div className="space-y-3">
  <p className="text-sm font-semibold">Прокрутка Kanban-доски</p>
  <RadioGroup aria-label="Прокрутка Kanban-доски" value={mode} disabled={disabled}
   onValueChange={value=>{if(value==="columns"||value==="page")onChange(value);}}
   className="gap-2">
   <label className="flex cursor-pointer items-start gap-3 rounded-lg border bg-card px-3 py-3 transition-colors hover:bg-accent/40">
    <RadioGroupItem value="columns" aria-label="Прокрутка каждой колонки" className="mt-0.5 shrink-0"/>
    <span className="space-y-1">
     <span className="block text-sm font-medium">Прокрутка каждой колонки</span>
     <span className="block text-xs leading-relaxed text-muted-foreground">
      Доска по высоте экрана, колонки прокручиваются отдельно.
     </span>
    </span>
   </label>
   <label className="flex cursor-pointer items-start gap-3 rounded-lg border bg-card px-3 py-3 transition-colors hover:bg-accent/40">
    <RadioGroupItem value="page" aria-label="Прокрутка всей страницы" className="mt-0.5 shrink-0"/>
    <span className="space-y-1">
     <span className="block text-sm font-medium">Прокрутка всей страницы</span>
     <span className="block text-xs leading-relaxed text-muted-foreground">
      Колонки растут по содержимому, прокручивается вся страница.
     </span>
    </span>
   </label>
  </RadioGroup>
 </div>;
}
