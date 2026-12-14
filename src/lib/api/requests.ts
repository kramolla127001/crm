import { gateway } from "../local-client";
// Board context is a restriction, not a credential. The server validates both boards.
export function requestGateway<T>(action:string,op:string,request_id:string,boardId:string|null|undefined,args:Record<string,unknown>={}):Promise<T>{
 return boardId?gateway<T>("crm_request_in_board",{board_id:boardId,request_id,action,args}):gateway<T>(op,{request_id,...args});
}
export type RequestRow={board_id?:string|null;id:string;number:string;title:string;process_id:string;process_name:string;stage_id:string;stage_name:string;revision:string;terminal:boolean;priority?:string;responsible_group?:{id:string;name:string}};
export type RequestPage={items:RequestRow[];next_before:string|null};
export type CreateOption={board_id?:string;process_id:string;process_name:string;department_id:string|null;department_name:string|null;team_id:string|null;team_name:string|null;version_id?:string};
export type CreatePage={items:CreateOption[];next_offset:number|null;access_revision?:string};
export type CompletionStatus={mode:"none"|"one"|"all"|"count";required:number;confirmed:number;responsible_count:number;ready:boolean;my_approved:boolean;can_approve:boolean};
export type CompletionOption={to_stage_id:string;name:string;completion:CompletionStatus};
export type TransitionChoice={to_stage_id:string;name:string;require_confirmation:boolean;terminal?:boolean;responsible_required?:boolean;can_assign_responsible?:boolean;can_override_wip?:boolean;wip_capacity_reached?:boolean;can_handoff?:boolean;can_transition_without_responsibles?:boolean;completion?:CompletionStatus;missing_required_fields?:{key:string;label:string}[];blocked_reason:"description"|"participant"|"completion"|"fields"|null};
export type RequestDetail=RequestRow&{description:string;priority:string;version_id:string;access_revision?:string;can_view_history?:boolean;can_view_participants?:boolean;can_edit_description:boolean;responsible_required?:boolean;stage_responsible_ids?:string[];stage_responsibles?:StageResponsible[];can_assign_responsible?:boolean;can_view_wip_audit?:boolean;can_override_wip?:boolean;completion_options?:CompletionOption[];transitions:TransitionChoice[]};
export const listRequests=(before:string|null=null)=>gateway<RequestPage>("crm_request_list",{limit:50,before});
export const listCreationOptions=(offset=0,boardId?:string|null)=>gateway<CreatePage>(boardId?"crm_board_request_create_options":"crm_request_create_options",{limit:100,offset,...(boardId?{board_id:boardId}:{})});
export const getRequest=(request_id:string,boardId?:string|null)=>requestGateway<RequestDetail>("detail","crm_request_detail",request_id,boardId);
export type RequestRouteSearch={request?:string;board?:string;view?:"table"|"kanban"};
// A URL selects a card; it is never evidence of permission to read it.
export function requestRouteSearch(search:Record<string,unknown>):RequestRouteSearch{
 const id=search["request"];
 const view=search["view"];
 const board=search["board"];
 return {...(typeof id==="string"&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(id)?{request:id.toLowerCase(),...(typeof board==="string"&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(board)?{board:board.toLowerCase()}: {})}:{}),...(view==="table"||view==="kanban"?{view}:{})};
}
export const createRequest=(option:CreateOption,title:string,description:string,operation_id:string)=>gateway<{id:string;number:string;revision:string;stage_id:string;replayed:boolean}>("crm_request_create",{
 operation_id,process_id:option.process_id,department_id:option.department_id,team_id:option.team_id,title,description});
export const editRequestDescription=(request_id:string,revision:string,description:string,boardId?:string|null)=>requestGateway<{id:string;revision:string;changed:boolean}>("edit_description","crm_request_edit_description",request_id,boardId,{revision,description});
export const transitionRequest=(request_id:string,revision:string,to_stage_id:string,confirmed:boolean,boardId?:string|null)=>requestGateway<{id:string;revision:string;stage_id:string}>("transition","crm_request_transition",request_id,boardId,{revision,to_stage_id,confirmed});
export const optionKey=(o:CreateOption)=>[o.process_id,o.department_id??"",o.team_id??""].join(":");
export const optionLabel=(o:CreateOption)=>[o.process_name,o.department_name,o.team_name].filter(Boolean).join(" / ");
export const blockedReason=(reason:TransitionChoice["blocked_reason"])=>reason==="description"?"Заполните описание заявки.":reason==="participant"?"Назначьте активного участника.":reason==="fields"?"Не выполнены условия полей для перехода. Откройте карточку заявки.":reason==="completion"?"Не набрано необходимое количество подтверждений ответственных. Откройте карточку заявки.":null;

export type Participant={id:string;name:string;assigned:boolean;can_add:boolean;can_be_responsible?:boolean};
export type ParticipantPage={access_revision?:string;items:Participant[];next_offset:number|null;revision:string;editable:boolean};
export type RequestEvent={revision:string;action:string;actor_name:string;created_at:string;details:Record<string,unknown>};
export type HistoryPage={items:RequestEvent[];next_before:string|null};
export const listParticipants=(request_id:string,offset=0,boardId?:string|null)=>requestGateway<ParticipantPage>("participants","crm_request_participants",request_id,boardId,{limit:50,offset});
export const listHandoffCandidates=(request_id:string,to_stage_id:string,offset=0,boardId?:string|null)=>requestGateway<ParticipantPage>("participants","crm_request_handoff_candidates",request_id,boardId,{limit:50,offset,to_stage_id});
export const setParticipant=(request_id:string,revision:string,user_id:string,active:boolean,boardId?:string|null)=>
 requestGateway<{id:string;revision:string;changed:boolean}>("participant_set","crm_request_participant_set",request_id,boardId,{revision,user_id,active});
export const listRequestHistory=(request_id:string,before:string|null=null,boardId?:string|null)=>requestGateway<HistoryPage>("history","crm_request_history",request_id,boardId,{limit:50,before});
export function eventLabel(action:string):string {
 switch(action){
  case "request.created":return "Заявка создана";
  case "request.description.updated":return "Описание изменено";
  case "request.transitioned":return "Этап изменён";
  case "request.participant.added":return "Участник назначен";
  case "request.participant.removed":return "Участник исключён";
  case "request.custom_fields.updated":return "Пользовательские поля изменены";
  case "request.transition.approved":return "Ответственный подтвердил выполнение";
  case "request.transition.approval_withdrawn":return "Ответственный отозвал подтверждение";
  case "request.stage_responsible.changed":return "Ответственный за этап изменён";
  default:return action;
 }
}

export const createRequestOverride=(option:CreateOption,title:string,description:string,operation_id:string,wip_reason:string)=>gateway<{id:string;number:string;revision:string;stage_id:string;replayed:boolean}>("crm_request_create_override",{
 operation_id,process_id:option.process_id,department_id:option.department_id,team_id:option.team_id,title,description,wip_reason});

export type StageResponsible={id:string;name:string;needs_review:boolean};
export type MultiResponsibilityResult={id:string;revision:string;stage_responsible_ids:string[];changed:boolean};
export type MultiHandoffResult={id:string;revision:string;stage_id:string;stage_responsible_ids:string[]};
export type InitialResponsibilityPage={version_id?:string;access_revision?:string;responsible_required:boolean;can_assign:boolean;can_override_wip:boolean;items:{id:string;name:string}[];next_offset:number|null};
export const listInitialResponsibles=(option:CreateOption,offset=0,boardId?:string|null)=>gateway<InitialResponsibilityPage>(boardId?"crm_board_request_create_responsible_options":"crm_request_create_responsible_options",{process_id:option.process_id,department_id:option.department_id,team_id:option.team_id,limit:50,offset,...(boardId?{board_id:boardId}:{})});
export const setStageResponsibles=(request_id:string,revision:string,employee_ids:string[],wip_reason:string|null=null,boardId?:string|null)=>requestGateway<MultiResponsibilityResult>("responsibles_set","crm_request_responsibles_set",request_id,boardId,{revision,employee_ids,wip_reason});
export const handoffRequestMany=(request_id:string,revision:string,to_stage_id:string,confirmed:boolean,next_responsible_ids:string[],wip_reason:string|null=null,boardId?:string|null)=>requestGateway<MultiHandoffResult>("handoff_many","crm_request_handoff_many",request_id,boardId,{revision,to_stage_id,confirmed,next_responsible_ids,wip_reason});
export const createRequestWithResponsibles=(option:CreateOption,title:string,description:string,operation_id:string,employee_ids:string[],wip_reason:string|null=null)=>gateway<{id:string;number:string;revision:string;stage_id:string;stage_responsible_ids:string[];replayed:boolean}>("crm_request_create_with_responsibles",{operation_id,process_id:option.process_id,department_id:option.department_id,team_id:option.team_id,title,description,employee_ids,wip_reason});

export const setTransitionApproval=(request_id:string,revision:string,to_stage_id:string,approved:boolean,boardId?:string|null)=>requestGateway<{id:string;revision:string;changed:boolean;completion:CompletionStatus}>("approval_set","crm_request_transition_approval_set",request_id,boardId,{revision,to_stage_id,approved});

export type FieldValue=string|boolean|null;
export type RequestField={key:string;label:string;kind:import("./processes").FieldKind;options:import("./processes").FieldOption[];value:FieldValue;editable:boolean;section?:string;help_text?:string;tab_id?:string;tab_label?:string;section_id?:string};
export type RequestFieldsPage={access_revision?:string;revision:string;items:RequestField[]};
export const getRequestFields=(request_id:string,boardId?:string|null)=>requestGateway<RequestFieldsPage>("fields","crm_request_fields",request_id,boardId);
export const setRequestFields=(request_id:string,revision:string,patch:Record<string,FieldValue>,boardId?:string|null)=>requestGateway<{id:string;revision:string;changed:boolean}>("fields_set","crm_request_fields_set",request_id,boardId,{revision,patch});

export type InitialFieldOptions={version_id:string;access_revision?:string;blocked:boolean;items:(RequestField&{required:boolean})[]};
export const getInitialFieldOptions=(option:CreateOption,boardId?:string|null)=>gateway<InitialFieldOptions>(boardId?"crm_board_request_create_field_options":"crm_request_create_field_options",{process_id:option.process_id,department_id:option.department_id,team_id:option.team_id,...(boardId?{board_id:boardId}:{})});
export const createConfiguredRequest=(option:CreateOption,title:string,description:string,operation_id:string,employee_ids:string[],wip_reason:string|null,version_id:string,initial_values:Record<string,Exclude<FieldValue,null>>,board_id?:string)=>gateway<{id:string;number:string;revision:string;stage_id:string;stage_responsible_ids:string[];replayed:boolean}>(board_id?"crm_board_request_create_configured":"crm_request_create_configured",{operation_id,process_id:option.process_id,department_id:option.department_id,team_id:option.team_id,title,description,employee_ids,wip_reason,version_id,initial_values,...(board_id?{board_id}:{})});
