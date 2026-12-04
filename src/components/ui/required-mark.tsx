import {Tooltip,TooltipContent,TooltipTrigger,TooltipProvider} from "@/components/ui/tooltip";

/** Shared explanation for the required-field asterisk. */
export function RequiredMark(){
 return <TooltipProvider delayDuration={250}><Tooltip>
  <TooltipTrigger asChild>
   <span tabIndex={-1} className="cursor-help text-tone-danger"
    role="img" aria-label="Обязательное поле"> *</span>
  </TooltipTrigger>
  <TooltipContent side="top">Обязательное поле — необходимо заполнить</TooltipContent>
 </Tooltip></TooltipProvider>;
}
