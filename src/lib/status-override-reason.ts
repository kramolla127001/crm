import type {Field,Values} from "@/components/tasks/detail/command-dialog";
import {isReworkDestination} from "@/lib/rework-selection";
import type {TaskStatus} from "@/lib/types";

/**
 * A manual transfer into either rework stage requires a written explanation.
 * Both fields share one value, but only the appropriate label/requirement is
 * visible in the command dialog for the selected destination.
 */
export function statusOverrideReasonFields():Field[]{
 const rework=(values:Values)=>isReworkDestination(String(values["status"]??"") as TaskStatus);
 const cancelling=(values:Values)=>values["status"]==="cancelled";
 return [
  {name:"reason",label:"Причина доработки",type:"textarea",required:true,
   placeholder:"Опишите, что именно нужно исправить",showIf:rework},
  {name:"reason",label:"Причина отмены",type:"textarea",required:true,
   placeholder:"Укажите причину отмены заявки",showIf:cancelling},
  {name:"reason",label:"Причина изменения (необязательно)",type:"textarea",
   showIf:values=>!rework(values)&&!cancelling(values)},
 ];
}
