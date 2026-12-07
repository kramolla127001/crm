import { gateway } from "../local-client";
export type RequestRow={id:string;number:string;title:string;process_id:string;process_name:string;stage_id:string;stage_name:string;revision:string;terminal:boolean};
export type RequestPage={items:RequestRow[];next_before:string|null};
export type CreateOption={process_id:string;process_name:string;department_id:string|null;department_name:string|null;team_id:string|null;team_name:string|null};
export type CreatePage={items:CreateOption[];next_offset:number|null};
export type TransitionChoice={to_stage_id:string;name:string;require_confirmation:boolean;blocked_reason:"description"|"participant"|null};
export type RequestDetail=RequestRow&{description:string;priority:string;version_id:string;can_edit_description:boolean;transitions:TransitionChoice[]};
export const listRequests=(before:string|null=null)=>gateway<RequestPage>("crm_request_list",{limit:50,before});
export const listCreationOptions=(offset=0)=>gateway<CreatePage>("crm_request_create_options",{limit:100,offset});
export const getRequest=(request_id:string)=>gateway<RequestDetail>("crm_request_detail",{request_id});
export const createRequest=(option:CreateOption,title:string,description:string)=>gateway<{id:string;number:string;revision:string;stage_id:string}>("crm_request_create",{
 process_id:option.process_id,department_id:option.department_id,team_id:option.team_id,title,description});
export const editRequestDescription=(request_id:string,revision:string,description:string)=>gateway<{id:string;revision:string;changed:boolean}>("crm_request_edit_description",{request_id,revision,description});
export const transitionRequest=(request_id:string,revision:string,to_stage_id:string,confirmed:boolean)=>gateway<{id:string;revision:string;stage_id:string}>("crm_request_transition",{request_id,revision,to_stage_id,confirmed});
export const optionKey=(o:CreateOption)=>[o.process_id,o.department_id??"",o.team_id??""].join(":");
export const optionLabel=(o:CreateOption)=>[o.process_name,o.department_name,o.team_name].filter(Boolean).join(" / ");
export const blockedReason=(reason:TransitionChoice["blocked_reason"])=>reason==="description"?"Заполните описание заявки.":reason==="participant"?"Назначьте активного участника.":null;
