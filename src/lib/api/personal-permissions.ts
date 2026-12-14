import {gateway} from "../local-client";
export type OverrideOperation={key:string;label:string;group:string;inherited:boolean;override:boolean|null;effective:boolean};
export type OverrideSnapshot={configuration_revision:string;active:boolean;operations:OverrideOperation[]};
export const getGlobalOverrides=(user_id:string)=>gateway<OverrideSnapshot>("crm_global_override_get",{user_id});
export const saveGlobalOverride=(user_id:string,key:string,allowed:boolean|null,configuration_revision:string)=>gateway<{configuration_revision:string}>("crm_global_override_set",{user_id,key,allowed,configuration_revision});
export type BoardScope="all"|"created"|"assigned"|"team"|"department";
export const BOARD_SCOPE_LABELS:Record<BoardScope,string>={all:"Все",created:"Созданные",assigned:"Назначенные",team:"Команда",department:"Подразделение"};
export type BoardRule={operation:string;scope:BoardScope;allowed:boolean};
export type AclProfile={id:string;kind:"template"|"member";name:string|null;employee_id:string|null;template_id:string|null;active:boolean;rules:BoardRule[]};
export type BoardAclSnapshot={configuration_revision:string;employees:{id:string;name:string;active:boolean;role:string}[];operations:{key:string;label:string;scopes:BoardScope[]}[];profiles:AclProfile[]};
export type AclDraft=Omit<AclProfile,"id">&{id:string|null};
export const getBoardAcl=(board_id:string)=>gateway<BoardAclSnapshot>("crm_board_acl_get",{board_id});
export const saveBoardAcl=(board_id:string,configuration_revision:string,draft:AclDraft)=>gateway<{id:string;configuration_revision:string}>("crm_board_acl_profile_save",{board_id,configuration_revision,profile_id:draft.id,kind:draft.kind,name:draft.name,employee_id:draft.employee_id,template_id:draft.template_id,active:draft.active,rules:draft.rules});

export type StageRule=BoardRule&{stage_id:string};
export type FieldRule={stage_id:string;field_key:string;access:"hidden"|"read"|"edit"};
export type TransitionRule={from_stage_id:string;to_stage_id:string;allowed:boolean};
export type VersionRules={stage_rules:StageRule[];fields:FieldRule[];transitions:TransitionRule[]};
export type AclDetail={configuration_revision:string;configured:boolean;inherited_configured:boolean;versions:{id:string;name:string;version_no:number;current?:boolean;effective_from?:string}[];stages:{id:string;name:string}[];field_definitions:{key:string;label:string}[];edges:{from_stage_id:string;to_stage_id:string;from_name:string;to_name:string}[];rules:VersionRules;inherited:VersionRules};
export const getAclDetail=(board_id:string,profile_id:string,version_id:string|null)=>gateway<AclDetail>("crm_board_acl_detail_get",{board_id,profile_id,version_id});
export const saveAclDetail=(board_id:string,profile_id:string,version_id:string,configuration_revision:string,rules:VersionRules)=>gateway<{configuration_revision:string}>("crm_board_acl_detail_save",{board_id,profile_id,version_id,configuration_revision,...rules});

export const copyBoardTemplate=(board_id:string,source_id:string,name:string,configuration_revision:string)=>gateway<{id:string;configuration_revision:string}>("crm_board_acl_template_copy",{board_id,source_id,name,configuration_revision});

export type EmployeeBoardAccessRow={id:string;name:string;active:boolean;member_id:string|null;member_active:boolean|null;template_name:string|null;template_active:boolean|null;effective_visible:boolean};
export type EmployeeBoardAccessPage={configuration_revision:string;actor_active:boolean;items:EmployeeBoardAccessRow[];next_offset:number|null};
export const getEmployeeBoardAccess=(user_id:string,offset=0)=>gateway<EmployeeBoardAccessPage>("crm_employee_board_access",{user_id,limit:50,offset});
