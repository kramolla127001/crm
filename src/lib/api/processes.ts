import { gateway } from "../local-client";
import {policyProblems,remapAnalyticsPolicy,pruneAnalyticsPolicy,type AnalyticsPolicy} from "../analytics-policy";

export type ProcessStage = { id: string; name: string; is_initial: boolean; is_terminal: boolean; responsible_required?: boolean };
export type CompletionMode="none"|"one"|"all"|"count";
export type ProcessTransition = {
  from_stage_id: string; to_stage_id: string;
  require_description: boolean; require_participant: boolean; require_confirmation: boolean;
  allowed_roles: string[];
  completion_mode?: CompletionMode; completion_count?: number|null; required_field_keys?:string[];field_conditions?:FieldCondition[];field_condition_groups?:FieldCondition[][];
};
export const fieldKinds=["text","multiline","integer","decimal","boolean","date","select"] as const;
export type FieldKind=(typeof fieldKinds)[number];
export type FieldOption={id:string;label:string};
export type FieldAccessMode="hidden"|"read"|"edit";
export type StageFieldAccess={stage_id:string;role_slug:string;mode:FieldAccessMode};
export type FieldDefinition={key:string;label:string;kind:FieldKind;options:FieldOption[];view_roles:string[];edit_roles:string[];required_at_create?:boolean;stage_access?:StageFieldAccess[];help_text?:string;detail_section?:string;create_section?:string|null;create_position?:number|null};
export type FieldConditionOp="present"|"absent"|"eq"|"neq"|"gt"|"gte"|"lt"|"lte"|"between"|"contains"|"in";
export type FieldCondition={field_key:string;op:FieldConditionOp;value?:string|boolean|string[];upper?:string};
export function conditionOperators(kind:FieldKind):FieldConditionOp[]{
 const common:FieldConditionOp[]=["present","absent","eq"];
 if(kind==="boolean")return common;
 if(kind==="integer"||kind==="decimal"||kind==="date")return [...common,"neq","gt","gte","lt","lte","between"];
 if(kind==="select")return [...common,"neq","in"];
 return [...common,"neq","contains"];
}
function validConditionOperand(f:FieldDefinition,v:unknown):boolean{
 if(f.kind==="boolean")return typeof v==="boolean";
 if(typeof v!=="string")return false;
 switch(f.kind){
  case "text":return v.length<=500&&!!v.trim()&&!Array.from(v).some(ch=>{const code=ch.charCodeAt(0);return code<=31||code===127;});
  case "multiline":return v.length<=10000&&!!v.trim();
  case "integer":return /^-?(0|[1-9][0-9]{0,17})$/.test(v)&&v!=="-0";
  case "decimal":return /^-?(0|[1-9][0-9]{0,17})([.][0-9]{1,6})?$/.test(v)&&!(/^-0([.]0+)?$/).test(v);
  case "select":return f.options.some(o=>o.id===v);
  case "date":{
   if(!/^[0-9]{4}-[0-9]{2}-[0-9]{2}$/.test(v)||v.startsWith("0000"))return false;
   const d=new Date(v+"T00:00:00Z");
   return !Number.isNaN(d.getTime())&&d.toISOString().slice(0,10)===v;
  }
 }
}
function scaledDecimal(v:string):bigint{
 const negative=v.startsWith("-");
 const [whole="0",fraction=""]=v.replace(/^-/,"").split(".");
 return (negative?-1n:1n)*(BigInt(whole)*1000000n+BigInt(fraction.padEnd(6,"0")));
}
export function fieldConditionProblems(conditions:FieldCondition[],fields:FieldDefinition[]):string[]{
 if(conditions.length>50)return ["Не более 50 условий значений для одного перехода."];
 for(const c of conditions){
  const f=fields.find(x=>x.key===c.field_key);
  if(!f||!conditionOperators(f.kind).includes(c.op))return ["Проверьте поле и тип операции в условии перехода."];
  if(c.op==="present"||c.op==="absent"){
   if(c.value!==undefined||c.upper!==undefined)return ["Проверка заполненности не принимает значение."];
   continue;
  }
  if(c.op==="in"){
   if(!Array.isArray(c.value)||!c.value.length||c.value.length>100||new Set(c.value).size!==c.value.length||c.value.some(v=>!validConditionOperand(f,v))||c.upper!==undefined)return ["Выберите допустимые варианты списка без повторов."];
   continue;
  }
  if(!validConditionOperand(f,c.value))return ["Некорректное значение условия перехода."];
  if(c.op==="between"){
   if(typeof c.value!=="string"||typeof c.upper!=="string"||!validConditionOperand(f,c.upper))return ["Укажите обе границы диапазона."];
   if(f.kind==="date"?c.value>c.upper:scaledDecimal(c.value)>scaledDecimal(c.upper))return ["Нижняя граница не должна превышать верхнюю."];
  }else if(c.upper!==undefined)return ["Верхняя граница применима только к диапазону."];
 }
 return [];
}
export function transitionFieldConditions(edge:ProcessTransition):FieldCondition[]{
 return [...(edge.field_conditions??[]),...(edge.field_condition_groups??[]).flat()];
}
export function transitionConditionProblems(edge:ProcessTransition,fields:FieldDefinition[]):string[]{
 const common=edge.field_conditions??[],groups=edge.field_condition_groups??[];
 if(groups.length>10||common.length+groups.reduce((n,g)=>n+g.length,0)>50)return ["Не более 10 групп и 50 условий на переход."];
 if(groups.some(g=>g.length===0))return ["Группа альтернативных условий не может быть пустой."];
 return [...new Set([common,...groups].flatMap(g=>fieldConditionProblems(g,fields)))];
}
/** Conservative contradiction detection: only provably impossible conjunctions. */
export function conditionContradictions(conditions:FieldCondition[],fields:FieldDefinition[],requiredKeys:string[]=[]):string[]{
 if(fieldConditionProblems(conditions,fields).length)return [];
 const issues:string[]=[];
 for(const f of fields){
  const rules=conditions.filter(c=>c.field_key===f.key);
  if(!rules.length)continue;
  const absent=rules.some(c=>c.op==="absent");
  if(absent&&(requiredKeys.includes(f.key)||rules.some(c=>c.op!=="absent"))){issues.push(f.label+": одновременно требуется отсутствие и наличие значения.");continue;}
  if(absent)continue;
  if(f.kind==="boolean"||f.kind==="select"){
   let values:(boolean|string)[]=f.kind==="boolean"?[true,false]:f.options.map(o=>o.id);
   for(const c of rules){
    if(c.op==="eq")values=values.filter(v=>v===c.value);
    else if(c.op==="neq")values=values.filter(v=>v!==c.value);
    else if(c.op==="in"&&Array.isArray(c.value)){const allowed=c.value;values=values.filter(v=>typeof v==="string"&&allowed.includes(v));}
   }
   if(!values.length)issues.push(f.label+": нет значения, удовлетворяющего всем условиям.");
   continue;
  }
  if(f.kind==="integer"||f.kind==="decimal"||f.kind==="date"){
   const convert=(v:string)=>f.kind==="date"?BigInt(Date.parse(v+"T00:00:00Z")/86400000):scaledDecimal(v);
   const step=f.kind==="integer"?1000000n:1n;
   const bounds:{lo?:bigint;hi?:bigint}={};
   const lower=(v:bigint)=>{if(bounds.lo===undefined||v>bounds.lo)bounds.lo=v;};
   const upper=(v:bigint)=>{if(bounds.hi===undefined||v<bounds.hi)bounds.hi=v;};
   const excluded=new Set<bigint>();
   for(const c of rules){
    if(typeof c.value!=="string")continue;
    const v=convert(c.value);
    if(c.op==="eq"){lower(v);upper(v);}
    else if(c.op==="neq")excluded.add(v);
    else if(c.op==="gt")lower(v+step);
    else if(c.op==="gte")lower(v);
    else if(c.op==="lt")upper(v-step);
    else if(c.op==="lte")upper(v);
    else if(c.op==="between"&&typeof c.upper==="string"){lower(v);upper(convert(c.upper));}
   }
   if(bounds.lo!==undefined&&bounds.hi!==undefined){
    const l=bounds.lo,h=bounds.hi;
    const removed=BigInt([...excluded].filter(v=>v>=l&&v<=h).length);
    if(l>h||(h-l)/step+1n<=removed)issues.push(f.label+": несовместимые числовые или календарные границы.");
   }
   continue;
  }
  const eq=rules.find(c=>c.op==="eq");
  if(eq&&typeof eq.value==="string"){
   const value=eq.value;
   if(rules.some(c=>(c.op==="eq"&&c.value!==value)||(c.op==="neq"&&c.value===value)||(c.op==="contains"&&typeof c.value==="string"&&!value.includes(c.value))))issues.push(f.label+": несовместимые текстовые условия.");
  }
 }
 return issues;
}
export function transitionFeasibility(edge:ProcessTransition,fields:FieldDefinition[]){
 const common=edge.field_conditions??[],groups=edge.field_condition_groups??[];
 const shared=conditionContradictions(common,fields,edge.required_field_keys??[]);
 const alternatives=groups.map(g=>conditionContradictions([...common,...g],fields,edge.required_field_keys??[]));
 return {shared,alternatives,impossible:shared.length>0||(alternatives.length>0&&alternatives.every(a=>a.length>0))};
}
/** Advisory graph check, not a proof that a process is executable for a particular user. */
export function workflowFeasibilityWarnings(graph:ProcessGraph):string[]{
 const fields=graph.fields??[];
 const usable=graph.transitions.filter(e=>!transitionFeasibility(e,fields).impossible);
 const terminal=new Set(graph.stages.filter(s=>s.is_terminal).map(s=>s.id));
 const initial=graph.stages.filter(s=>s.is_initial).map(s=>s.id);
 const reachable=new Set(initial);
 const finishable=new Set(terminal);
 for(let i=0;i<graph.stages.length;i++){
  for(const e of usable){if(reachable.has(e.from_stage_id))reachable.add(e.to_stage_id);if(finishable.has(e.to_stage_id))finishable.add(e.from_stage_id);}
 }
 const warnings:string[]=[];
 for(const s of graph.stages){
  if(!reachable.has(s.id))warnings.push("Этап «"+s.name+"» недостижим через переходы без выявленных противоречий.");
  if(!finishable.has(s.id))warnings.push("Из этапа «"+s.name+"» не найден путь к завершению через такие переходы.");
 }
 return warnings;
}
export type FormContext="detail"|"create";
export type FormSection={id:string;label:string;field_keys:string[]};
export type FormTab={id:string;label:string;sections:FormSection[]};
export type FormLayout=Partial<Record<FormContext,FormTab[]>>;
export type ProcessGraph = { stages: ProcessStage[]; transitions: ProcessTransition[]; fields?:FieldDefinition[];form_layout?:FormLayout;analytics_policy?:AnalyticsPolicy };
export function formLayoutProblems(layout:FormLayout|undefined,fields:FieldDefinition[]):string[]{
 if(!layout)return [];
 const keys=new Set(fields.map(f=>f.key));
 const validId=(id:string)=>/^[a-z][a-z0-9_]{0,62}$/.test(id);
 const validLabel=(label:string)=>label.trim().length>0&&label.trim().length<=120;
 for(const context of ["detail","create"] as const){
  const tabs=layout[context];if(tabs===undefined)continue;
  const tabIds=new Set<string>(),sectionIds=new Set<string>(),assigned=new Set<string>();
  if(tabs.length>20)return ["Не более 20 вкладок в форме."];
  for(const tab of tabs){
   if(!validId(tab.id)||!validLabel(tab.label)||tabIds.has(tab.id))return ["Проверьте названия и уникальность вкладок."];
   tabIds.add(tab.id);
   for(const section of tab.sections){
    if(!validId(section.id)||!validLabel(section.label)||sectionIds.has(section.id))return ["Проверьте названия и уникальность секций."];
    sectionIds.add(section.id);
    for(const key of section.field_keys){
     if(!keys.has(key)||assigned.has(key))return ["Поле может входить только в одну секцию каждой формы."];
     assigned.add(key);
    }
   }
  }
  if(sectionIds.size>50)return ["Не более 50 секций в форме."];
 }
 return [];
}
export function pruneFormLayout(layout:FormLayout,fields:FieldDefinition[]):FormLayout{
 const keys=new Set(fields.map(f=>f.key));
 const next:FormLayout={};
 for(const context of ["detail","create"] as const){
  const tabs=layout[context];
  if(tabs!==undefined)next[context]=tabs.map(t=>({...t,sections:t.sections.map(s=>({...s,field_keys:s.field_keys.filter(k=>keys.has(k))}))}));
 }
 return next;
}
export function effectiveFieldAccess(field:FieldDefinition,stageId:string,role:string):FieldAccessMode{
 return field.stage_access?.find(a=>a.stage_id===stageId&&a.role_slug===role)?.mode??(field.edit_roles.includes(role)?"edit":field.view_roles.includes(role)?"read":"hidden");
}
export function fieldProblems(fields:FieldDefinition[],stages?:ProcessStage[]):string[]{
 const errors:string[]=[];
 const key=/^[a-z][a-z0-9_]{0,62}$/;
 if(fields.length>100||new Set(fields.map(f=>f.key)).size!==fields.length)errors.push("Не более 100 уникальных пользовательских полей.");
 if(fields.some(f=>!key.test(f.key)||!f.label.trim()||f.label.trim().length>120||!fieldKinds.includes(f.kind)||
  f.options.length>100||(f.kind==="select"?f.options.length===0:f.options.length!==0)||
  new Set(f.options.map(o=>o.id)).size!==f.options.length||f.options.some(o=>!key.test(o.id)||!o.label.trim()||o.label.trim().length>120)||
  f.view_roles.length>256||f.edit_roles.length>256||new Set(f.view_roles).size!==f.view_roles.length||new Set(f.edit_roles).size!==f.edit_roles.length||f.edit_roles.some(r=>!f.view_roles.includes(r))))errors.push("Проверьте названия, типы, варианты выбора и доступ к полям.");
 if(fields.some(f=>{const a=f.stage_access??[];return a.length>8192||new Set(a.map(x=>JSON.stringify([x.stage_id,x.role_slug]))).size!==a.length||a.some(x=>!x.role_slug||!["hidden","read","edit"].includes(x.mode)||(stages!==undefined&&!stages.some(s=>s.id===x.stage_id)));}))errors.push("Проверьте переопределения доступа на этапах.");
 if(fields.some(f=>(f.help_text!==undefined&&(typeof f.help_text!=="string"||f.help_text.length>1000))||
  (f.detail_section!==undefined&&(typeof f.detail_section!=="string"||f.detail_section.trim().length>120))||
  (f.create_section!=null&&(typeof f.create_section!=="string"||f.create_section.trim().length>120))||
  (f.create_position!=null&&(!Number.isInteger(f.create_position)||f.create_position<0||f.create_position>9999))))errors.push("Проверьте название секции, подсказку и порядок в форме создания.");
 return errors;
}
export type ProcessVersion = {
  process_id: string; version_id: string; version_no: number; name: string; published: boolean;
};
export type ProcessSnapshot = ProcessVersion & ProcessGraph & { graph_valid: boolean; configuration_revision: string };
export type EditorRole = { slug: string; name: string };
export type ProcessPage = {
  configuration_revision: string; items: (ProcessVersion & { active: boolean })[];
  next_offset: number | null; eligible_roles: EditorRole[];
};
export const createProcessRole = (name: string, configuration_revision: string) =>
  gateway<{role: EditorRole; configuration_revision: string}>("crm_role_create", {name, configuration_revision});
export const listProcessVersions = (offset = 0) =>
  gateway<ProcessPage>("crm_process_editor_list", { limit: 50, offset });
export const getProcessVersion = (version_id: string) =>
  gateway<ProcessSnapshot>("crm_process_editor_get", { version_id });
export const saveProcessDraft = (input: {
  configuration_revision: string; process_id: string | null; version_id: string | null;
  name: string | null; graph: ProcessGraph;
}) => gateway<ProcessSnapshot>("crm_process_draft_save", input);
export const publishProcessVersion = (version_id: string, configuration_revision: string) =>
  gateway<{ published: true; reload_required: true }>("crm_process_publish", { version_id, configuration_revision });

export const saveTransitionAccess = (version_id:string, configuration_revision:string,
 edge:Pick<ProcessTransition,"from_stage_id"|"to_stage_id">, allowed_roles:string[]) =>
  gateway<{saved:true;reload_required:true}>("crm_transition_access_set",{
    version_id,configuration_revision,from_stage_id:edge.from_stage_id,to_stage_id:edge.to_stage_id,allowed_roles,
  });

export function removeProcessStage(graph: ProcessGraph, id: string): ProcessGraph {
  return {
    ...(graph.analytics_policy!==undefined?{analytics_policy:pruneAnalyticsPolicy(graph.analytics_policy,graph.stages.filter(s=>s.id!==id))}:{}),
    ...(graph.form_layout!==undefined?{form_layout:graph.form_layout}:{}),
    ...(graph.fields!==undefined?{fields:graph.fields.map(f=>({...f,...(f.stage_access!==undefined?{stage_access:f.stage_access.filter(a=>a.stage_id!==id)}:{})}))}:{}),
    stages: graph.stages.filter(stage => stage.id !== id),
    transitions: graph.transitions.filter(edge => edge.from_stage_id !== id && edge.to_stage_id !== id),
  };
}
export function cloneProcessGraph(graph: ProcessGraph, newId: () => string = () => crypto.randomUUID()): ProcessGraph {
  const ids = new Map(graph.stages.map(stage => [stage.id, newId()]));
  return {
    ...(graph.analytics_policy!==undefined?{analytics_policy:remapAnalyticsPolicy(graph.analytics_policy,ids)}:{}),
    ...(graph.form_layout!==undefined?{form_layout:pruneFormLayout(graph.form_layout,graph.fields??[])}:{}),
    ...(graph.fields!==undefined?{fields:graph.fields.map(f=>({...f,options:f.options.map(o=>({...o})),view_roles:[...f.view_roles],edit_roles:[...f.edit_roles],...(f.stage_access!==undefined?{stage_access:f.stage_access.map(a=>({...a,stage_id:ids.get(a.stage_id)!}))}:{})}))}:{}),
    stages: graph.stages.map(stage => ({ ...stage, id: ids.get(stage.id)! })),
    transitions: graph.transitions.map(edge => ({
      ...edge, from_stage_id: ids.get(edge.from_stage_id)!, to_stage_id: ids.get(edge.to_stage_id)!,
      // Transition permissions belong to the personal board ACL, not a process draft.
      allowed_roles: [],
      ...(edge.required_field_keys!==undefined?{required_field_keys:[...edge.required_field_keys]}:{}),
      ...(edge.field_conditions!==undefined?{field_conditions:edge.field_conditions.map(c=>({...c,...(Array.isArray(c.value)?{value:[...c.value]}:{})}))}:{}),
      ...(edge.field_condition_groups!==undefined?{field_condition_groups:edge.field_condition_groups.map(g=>g.map(c=>({...c,...(Array.isArray(c.value)?{value:[...c.value]}:{})})))}:{}),
    })),
  };
}
/** Advisory client validation only. Server always revalidates on publication. */
export function graphProblems(graph: ProcessGraph): string[] {
  const { stages, transitions } = graph;
  const problems: string[] = [...fieldProblems(graph.fields??[],stages),...formLayoutProblems(graph.form_layout,graph.fields??[]),...policyProblems(graph.analytics_policy,stages)];
  const fieldKeys=new Set((graph.fields??[]).map(f=>f.key));
  if(transitions.some(e=>{const keys=e.required_field_keys??[];return keys.length>100||new Set(keys).size!==keys.length||keys.some(k=>!fieldKeys.has(k));})) problems.push("Условия переходов ссылаются на отсутствующие или повторяющиеся поля.");
  for(const e of transitions)for(const issue of transitionConditionProblems(e,graph.fields??[]))if(!problems.includes(issue))problems.push(issue);
  if (stages.length < 2 || stages.length > 32) problems.push("Необходимо от 2 до 32 этапов.");
  const initial = stages.filter(s => s.is_initial);
  const terminal = stages.filter(s => s.is_terminal);
  if (initial.length !== 1) problems.push("Выберите ровно один начальный этап.");
  if (!terminal.length) problems.push("Добавьте завершающий этап.");
  const ids = new Set(stages.map(s => s.id));
  const terminalIds = new Set(terminal.map(s => s.id));
  const edgeKeys = new Set(transitions.map(e => e.from_stage_id + ":" + e.to_stage_id));
  if (ids.size !== stages.length || edgeKeys.size !== transitions.length ||
    stages.some(s => !s.name.trim() || s.name.trim().length > 120 || (s.is_terminal && (s.is_initial || s.responsible_required===true))) ||
    transitions.some(e => !ids.has(e.from_stage_id) || !ids.has(e.to_stage_id) ||
      e.from_stage_id === e.to_stage_id || terminalIds.has(e.from_stage_id))) {
    problems.push("Проверьте названия этапов и связи: дубликаты, петли и выход из конечного этапа недопустимы.");
  }
  if(transitions.some(e=>{const mode=e.completion_mode??"none";return !["none","one","all","count"].includes(mode)||(mode==="count"? !Number.isInteger(e.completion_count)||Number(e.completion_count)<1||Number(e.completion_count)>100:e.completion_count!=null);})) problems.push("Проверьте количество подтверждений ответственных: от 1 до 100 для количественного условия.");
  function visit(seeds: string[], reverse: boolean) {
    const seen = new Set(seeds);
    const queue = [...seeds];
    for (let i = 0; i < queue.length; i++) {
      const current = queue[i];
      for (const edge of transitions) {
        const from = reverse ? edge.to_stage_id : edge.from_stage_id;
        const to = reverse ? edge.from_stage_id : edge.to_stage_id;
        if (from === current && !seen.has(to)) { seen.add(to); queue.push(to); }
      }
    }
    return seen;
  }
  const reachable = visit(initial.map(s => s.id), false);
  const finishable = visit(terminal.map(s => s.id), true);
  if (stages.some(s => !reachable.has(s.id))) problems.push("Не все этапы достижимы от начала.");
  if (stages.some(s => !finishable.has(s.id))) problems.push("Не из всех этапов можно завершить процесс.");
  return problems;
}

/** Atomic initial publication: the server creates board columns from the saved graph. */
export const publishPrimaryBoard = (version_id:string, configuration_revision:string, allowed_roles:string[]) =>
  gateway<import("./canonical-boards").BoardConfig & {version_id:string;published:true}>("crm_primary_board_publish",{version_id,configuration_revision,allowed_roles});

export type PrimaryBoardContext={board:Omit<import("./canonical-boards").BoardConfig,"configuration_revision">;latest_version_id:string;configuration_revision:string};
export const getPrimaryBoardContext=(version_id:string)=>gateway<PrimaryBoardContext>("crm_primary_board_context",{version_id});
export const updatePrimaryBoard=(version_id:string,configuration_revision:string,column_mapping:Record<string,string>)=>gateway<import("./canonical-boards").BoardConfig & {version_id:string;published:true}>("crm_primary_board_update",{version_id,configuration_revision,column_mapping});

/** Board-first configuration. Technical graph IDs are not independent user objects. */
export type UnifiedBoardConfiguration={
  board:Omit<import("./canonical-boards").BoardConfig,"configuration_revision">;
  graph:ProcessSnapshot;
  configuration_revision:string;
};
export const getUnifiedBoardConfiguration=(board_id:string)=>
  gateway<UnifiedBoardConfiguration>("crm_board_configuration_get",{board_id});
export const createUnifiedBoard=(input:{configuration_revision:string;operation_id:string;name:string;graph:ProcessGraph})=>
  gateway<import("./canonical-boards").BoardConfig & {version_id:string;published:true;operation_id:string}>("crm_board_create",input);

export const updateUnifiedBoard=(input:{board_id:string;configuration_revision:string;operation_id:string;name:string;active:boolean;graph:ProcessGraph})=>
  gateway<import("./canonical-boards").BoardConfig & {version_id:string;published:true;operation_id:string;access_review_required:boolean}>("crm_board_configuration_update",input);
