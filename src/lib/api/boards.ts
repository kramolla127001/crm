import { gateway } from "../local-client";

export const colors = {
  slate: { label: "Серо-синий", value: "#768798" },
  blue: { label: "Синий", value: "#53789B" },
  teal: { label: "Сине-зелёный", value: "#618988" },
  violet: { label: "Лиловый", value: "#857B9B" },
  steel: { label: "Стальной", value: "#63738F" },
};
export type Stage = { id: string; name: string; color: keyof typeof colors; next: string[] };
export type Board = { id: string; name: string; revision: number; stages: Stage[] };
export type BoardRequest = { id: string; title: string; stage_id: string; version: number };
export const listBoards = () => gateway<Board[]>("board_list");
export const listRequests = (id: string) => gateway<BoardRequest[]>("board_requests", {board_id:id});
