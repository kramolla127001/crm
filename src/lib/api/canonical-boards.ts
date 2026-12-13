import { gateway } from "../local-client";
import type {RequestPage} from "./requests";
export type BoardRow={id:string;name:string;active:boolean};
export type BoardColumn={id:string;name:string};
export type BoardColumnConfig=BoardColumn&{stage_ids:string[]};
export type BoardCreationContext={process_id:string;version_id:string};
export type BoardView=BoardRow&{columns:BoardColumn[];creation_contexts?:BoardCreationContext[]};
export type BoardConfig=BoardRow&{columns:BoardColumnConfig[];allowed_roles:string[];configuration_revision:string;creation_contexts?:BoardCreationContext[]};
/** Missing metadata from an older gateway fails closed, not as unrestricted creation. */
export function boardCreationOptions<T extends {process_id:string}>(options:T[],contexts:readonly BoardCreationContext[]|undefined):T[]{
 const allowed=new Set((contexts??[]).map(c=>c.process_id));
 return options.filter(o=>allowed.has(o.process_id));
}
export function boardCreationMatches(contexts:readonly BoardCreationContext[]|undefined,process:string,version:string):boolean{
 return (contexts??[]).some(c=>c.process_id===process&&c.version_id===version);
}
export type BoardPage={items:BoardRow[];next_offset:number|null;configuration_revision?:string};
export type BoardSave={board_id:string|null;name:string;active:boolean;columns:BoardColumnConfig[];allowed_roles:string[];configuration_revision:string};
export const listBoards=(offset=0)=>gateway<BoardPage>("crm_board_list",{limit:50,offset});
export async function listActiveBoards(load:(offset:number)=>Promise<BoardPage>=listBoards):Promise<BoardRow[]>{
 const boards=new Map<string,BoardRow>();
 let offset=0;
 for(let page=0;page<1000;page++){
  const result=await load(offset);
  for(const row of result.items){if(row.active)boards.set(row.id,row);else boards.delete(row.id);}
  if(result.next_offset===null)return [...boards.values()];
  if(!Number.isSafeInteger(result.next_offset)||result.next_offset<=offset)throw new Error("Некорректная пагинация досок.");
  offset=result.next_offset;
 }
 throw new Error("Не удалось подтвердить полный список досок.");
}
export function resolveActiveBoard(boards:BoardRow[],preferred:string|null):string|null{
 return boards.find(row=>row.active&&row.id===preferred)?.id??boards.find(row=>row.active)?.id??null;
}
export const getBoard=(board_id:string)=>gateway<BoardView|BoardConfig>("crm_board_get",{board_id});
export const saveBoard=(input:BoardSave)=>gateway<BoardConfig>("crm_board_save",input);
export const listBoardCards=(board_id:string,column_id:string,before:string|null=null)=>gateway<RequestPage>("crm_board_cards",{board_id,column_id,limit:50,before});
export function isBoardConfig(board:BoardView|BoardConfig):board is BoardConfig {
 return "configuration_revision" in board&&"allowed_roles" in board;
}
export function boardProblems(columns:BoardColumnConfig[]):string[]{
 const issues:string[]=[];
 if(columns.length<1||columns.length>24)issues.push("Добавьте от 1 до 24 колонок.");
 if(columns.some(c=>!c.name.trim()||c.name.trim().length>120))issues.push("Укажите названия колонок до 120 символов.");
 if(new Set(columns.map(c=>c.id)).size!==columns.length)issues.push("Идентификаторы колонок повторяются.");
 const stages=columns.flatMap(c=>c.stage_ids);
 if(stages.length>512)issues.push("Не более 512 этапов на доске.");
 if(new Set(stages).size!==stages.length)issues.push("Один этап может находиться только в одной колонке доски.");
 return issues;
}

/** Reorder presentation columns, without changing stage membership or IDs. */
export function moveBoardColumn(columns: BoardColumnConfig[], id: string, delta: -1 | 1): BoardColumnConfig[] {
  const index = columns.findIndex(c => c.id === id);
  const target = index + delta;
  if (index < 0 || target < 0 || target >= columns.length) return columns;
  const current = columns[index];
  const adjacent = columns[target];
  if (!current || !adjacent) return columns;
  const result = [...columns];
  result[index] = adjacent;
  result[target] = current;
  return result;
}

/** Selecting a stage explicitly moves it from any other column on this board. */
export function setBoardStage(columns: BoardColumnConfig[], columnId: string, stageId: string, selected: boolean): BoardColumnConfig[] {
  if (!columns.some(c => c.id === columnId)) return columns;
  return columns.map(c => {
    if (c.id === columnId) {
      return {...c, stage_ids: selected ? [...new Set([...c.stage_ids, stageId])] : c.stage_ids.filter(id => id !== stageId)};
    }
    return selected ? {...c, stage_ids: c.stage_ids.filter(id => id !== stageId)} : c;
  });
}

export function boardSaveProblems(input: BoardSave, eligibleRoles: readonly string[], currentRevision: string): string[] {
  const issues = boardProblems(input.columns);
  if (!input.name.trim() || input.name.trim().length > 120) issues.push("Укажите название доски до 120 символов.");
  if (input.allowed_roles.length > 256 || new Set(input.allowed_roles).size !== input.allowed_roles.length ||
      input.allowed_roles.some(role => !eligibleRoles.includes(role))) issues.push("Проверьте доступные роли (не более 256).");
  if (input.configuration_revision !== currentRevision) issues.push("Конфигурация изменилась. Откройте редактор заново.");
  return issues;
}

export type BoardMoveSource = { board_id:string; request_id:string; source_column_id:string; revision:string };
export type BoardMoveChoice = import("./requests").TransitionChoice & {column_id:string;column_name:string;direct_allowed?:boolean;can_assign_responsible?:boolean;can_override_wip?:boolean;wip_capacity_reached?:boolean};
export type BoardMoveOptions = {request_id:string;source_column_id:string;revision:string;choices:BoardMoveChoice[]};
export type BoardMoveCommand = BoardMoveSource & {target_column_id:string;to_stage_id:string;confirmed:boolean};
export const getBoardMoveOptions=(input:BoardMoveSource)=>gateway<BoardMoveOptions>("crm_board_move_options",input);
export const moveBoardCard=(input:BoardMoveCommand)=>gateway<{id:string;revision:string;stage_id:string}>("crm_board_move",input);
export const boardMoveChoices=(options:BoardMoveOptions,target:string|null)=>options.choices.filter(c=>target===null||c.column_id===target);

/** Only unambiguous transitions requiring no additional input may be dropped directly. */
export function directBoardDrop(options:BoardMoveOptions|undefined,source:BoardMoveSource,target:string):BoardMoveCommand|null{
 if(!options||target===source.source_column_id||options.request_id!==source.request_id||options.revision!==source.revision||options.source_column_id!==source.source_column_id)return null;
 const choices=boardMoveChoices(options,target).filter(c=>c.blocked_reason===null);
 if(choices.length!==1)return null;
 const choice=choices[0]!;
 if(choice.direct_allowed!==true||choice.require_confirmation!==false||choice.responsible_required===true)return null;
 return {...source,target_column_id:target,to_stage_id:choice.to_stage_id,confirmed:false};
}

export type BoardFilters={search:string;terminal:boolean|null};
export const defaultBoardFilters:BoardFilters={search:"",terminal:null};
export const cardFieldKeys=["number","process_name","stage_name","terminal"] as const;
export type CardField=typeof cardFieldKeys[number];
export type BoardDisplay={card_fields:CardField[];configuration_revision?:string};
export const listFilteredBoardCards=(board_id:string,column_id:string,before:string|null,filters:BoardFilters)=>
 gateway<RequestPage>("crm_board_cards_filtered",{board_id,column_id,before,limit:50,search:filters.search.trim(),terminal:filters.terminal});
export const getBoardDisplay=(board_id:string)=>gateway<BoardDisplay>("crm_board_display",{board_id});
export const saveBoardDisplay=(board_id:string,configuration_revision:string,card_fields:CardField[])=>
 gateway<BoardDisplay>("crm_board_display_set",{board_id,configuration_revision,card_fields});

export type SavedBoardView=BoardFilters&{id:string;name:string;card_fields:CardField[]|null;revision:string;column_order?:string[];hidden_columns?:string[];is_default?:boolean;group_by?:BoardGrouping};
export type BoardViewSave=BoardFilters&{view_id:string|null;revision:string|null;name:string;card_fields:CardField[]|null};
export const listBoardViews=(board_id:string)=>gateway<{items:SavedBoardView[]}>("crm_board_views",{board_id});
export const saveBoardView=(board_id:string,input:BoardViewSave)=>gateway<SavedBoardView>("crm_board_view_save",{board_id,...input,name:input.name.trim(),search:input.search.trim()});
export const archiveBoardView=(board_id:string,view_id:string,revision:string)=>gateway<{id:string;archived:boolean}>("crm_board_view_archive",{board_id,view_id,revision});

export type BoardAudience={team_id:string|null;employee_id:string|null;configuration_revision:string};
export const getBoardAudience=(board_id:string)=>gateway<BoardAudience>("crm_board_audience",{board_id});
export const setBoardAudience=(board_id:string,input:BoardAudience)=>gateway<BoardAudience>("crm_board_audience_set",{board_id,...input});
export const listSharedBoardViews=(board_id:string)=>gateway<{items:SavedBoardView[];can_manage:boolean}>("crm_board_shared_views",{board_id});
export const saveSharedBoardView=(board_id:string,input:BoardViewSave)=>gateway<SavedBoardView>("crm_board_shared_view_save",{board_id,...input,name:input.name.trim(),search:input.search.trim()});
export const archiveSharedBoardView=(board_id:string,view_id:string,revision:string)=>gateway<{id:string;archived:boolean}>("crm_board_shared_view_archive",{board_id,view_id,revision});

export type BoardColumnLayout={column_order:string[];hidden_columns:string[]};
export const defaultColumnLayout:BoardColumnLayout={column_order:[],hidden_columns:[]};
export const saveBoardViewLayout=(board_id:string,view_id:string,revision:string,shared:boolean,layout:BoardColumnLayout)=>gateway<BoardColumnLayout & {id:string;revision:string}>("crm_board_view_layout",{board_id,view_id,revision,shared,...layout});
/** Ignore removed IDs; append new columns in canonical order; never render an empty board due to a stale layout. */
export function applyBoardColumnLayout<T extends BoardColumn>(columns:T[],layout:BoardColumnLayout):T[]{
 const byId=new Map(columns.map(c=>[c.id,c]));
 const ids=[...new Set([...layout.column_order,...columns.map(c=>c.id)])];
 const ordered=ids.flatMap(id=>{const c=byId.get(id);return c?[c]:[];});
 const visible=ordered.filter(c=>!layout.hidden_columns.includes(c.id));
 return visible.length?visible:ordered;
}

export const saveBoardViewComplete=(board_id:string,shared:boolean,input:BoardViewSave,layout:BoardColumnLayout)=>gateway<SavedBoardView>("crm_board_view_save_complete",{board_id,shared,...input,...layout,name:input.name.trim(),search:input.search.trim()});

export const setPersonalBoardDefault=(board_id:string,view_id:string|null,revision:string|null)=>gateway<{default_view_id:string|null}>("crm_board_view_default",{board_id,view_id,revision});

export type ViewAssignmentSource="personal"|"employee"|"team"|"role"|"standard";
export type EffectiveBoardView={source:ViewAssignmentSource;view:SavedBoardView|null};
export type BoardAssignmentTarget={employee_id:string|null;team_id:string|null;role_slug:string|null};
export type BoardViewAssignment=BoardAssignmentTarget&{id:string;board_id:string;view_id:string;priority:number};
export type AssignmentOption={id:string;name:string};
export type BoardAssignmentDirectory={configuration_revision:string;items:BoardViewAssignment[];employees:AssignmentOption[];teams:AssignmentOption[];roles:AssignmentOption[];views:AssignmentOption[]};
export const getEffectiveBoardView=(board_id:string)=>gateway<EffectiveBoardView>("crm_board_effective_view",{board_id});
export const getBoardViewAssignments=(board_id:string)=>gateway<BoardAssignmentDirectory>("crm_board_view_assignments",{board_id});
export const setBoardViewAssignment=(board_id:string,input:BoardAssignmentTarget&{configuration_revision:string;view_id:string|null;priority:number})=>gateway<{configuration_revision:string;assignment:BoardViewAssignment|null}>("crm_board_view_assignment_set",{board_id,...input});

export type BoardGrouping="none"|"process"|"priority"|"responsible";
export const normalizeBoardGrouping=(value:unknown):BoardGrouping=>value==="process"||value==="priority"||value==="responsible"?value:"none";
export const saveBoardViewGrouped=(board_id:string,shared:boolean,input:BoardViewSave,layout:BoardColumnLayout,group_by:BoardGrouping)=>gateway<SavedBoardView>("crm_board_view_save_grouped",{board_id,shared,...input,...layout,group_by,name:input.name.trim(),search:input.search.trim()});
