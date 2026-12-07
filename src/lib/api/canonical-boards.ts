import { gateway } from "../local-client";
import type {RequestPage} from "./requests";
export type BoardRow={id:string;name:string;active:boolean};
export type BoardColumn={id:string;name:string};
export type BoardColumnConfig=BoardColumn&{stage_ids:string[]};
export type BoardView=BoardRow&{columns:BoardColumn[]};
export type BoardConfig=BoardRow&{columns:BoardColumnConfig[];allowed_roles:string[];configuration_revision:string};
export type BoardPage={items:BoardRow[];next_offset:number|null;configuration_revision?:string};
export type BoardSave={board_id:string|null;name:string;active:boolean;columns:BoardColumnConfig[];allowed_roles:string[];configuration_revision:string};
export const listBoards=(offset=0)=>gateway<BoardPage>("crm_board_list",{limit:50,offset});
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
