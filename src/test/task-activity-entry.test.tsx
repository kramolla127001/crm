// @vitest-environment jsdom
import {afterEach,describe,expect,it} from "vitest";
import {cleanup,render,screen,within} from "@testing-library/react";
import {TaskActivityEntry} from "@/components/tasks/detail/task-activity-entry";
import {activityStatusTransition,activityDetails} from "@/lib/task-activity";
import type {ActivityTimelineEntry} from "@/lib/task-activity";
import type {Profile} from "@/lib/types";

afterEach(cleanup);
const profiles=new Map<string,Profile>();
const activity=(before:string,after:string):ActivityTimelineEntry=>({
 id:"transition-event",actor_id:null,source:"event",
 action:"change_status",created_at:"2026-11-20T09:00:00Z",
 status:"to_do",details:{
  before:{status:before},after:{status:after},
  payload:{reason:"Переход согласован"},
 },
});

describe("Status changes in task history",()=>{
 it("renders old and new status as separate colored badges with an arrow, not a text detail",()=>{
  const item=activity("to_do","in_progress");
  expect(activityStatusTransition(item)).toEqual({from:"to_do",to:"in_progress"});
  // Keep the raw structured detail intact for other consumers.
  expect(activityDetails(item)).toContainEqual({
   label:"Переход",value:"К выполнению → В работе",
  });
  render(<TaskActivityEntry item={item} profiles={profiles} showStatus/>);
  const transition=screen.getByLabelText("Переход статуса");
  expect(within(transition).getByText("К выполнению")).toBeInTheDocument();
  expect(within(transition).getByText("В работе")).toBeInTheDocument();
  expect(within(transition).getAllByText(/.+/)).toHaveLength(2);
  expect(screen.queryByText("К выполнению → В работе")).not.toBeInTheDocument();
  expect(screen.queryByText("Переход:")).not.toBeInTheDocument();
  expect(screen.getByText("Переход согласован")).toBeInTheDocument();
 });
 it("shows the same tags for workflow transitions, not only manual status changes",()=>{
  const item={...activity("review","rework"),action:"reject_ai"};
  render(<TaskActivityEntry item={item} profiles={profiles} showStatus/>);
  const transition=screen.getByLabelText("Переход статуса");
  expect(within(transition).getByText("Проверка")).toBeInTheDocument();
  expect(within(transition).getByText("Доработка")).toBeInTheDocument();
 });
 it("retains the single event status badge for events without an actual transition",()=>{
  const item=activity("to_do","to_do");
  expect(activityStatusTransition(item)).toBeNull();
  render(<TaskActivityEntry item={item} profiles={profiles} showStatus/>);
  expect(screen.queryByLabelText("Переход статуса")).not.toBeInTheDocument();
  expect(screen.getByText("К выполнению")).toBeInTheDocument();
  expect(screen.queryByText("В работе")).not.toBeInTheDocument();
 });
 it("does not manufacture a transition from invalid historical data",()=>{
  const item=activity("not_a_status","in_progress");
  expect(activityStatusTransition(item)).toBeNull();
 });
});

describe("Compact history entries",()=>{
 const employees=new Map<string,Profile>([
  ["creator",{id:"creator",full_name:"Никита Алексеев",telegram:null,role:"creator",active:true}],
  ["designer",{id:"designer",full_name:"Дизайнер",telegram:null,role:"designer",active:true}],
 ]);
 it("renders the creator's name without an avatar or unnecessary empty rows",()=>{
  const item:ActivityTimelineEntry={...activity("to_do","to_do"),action:"created",actor_id:"creator",details:null};
  const {container}=render(<TaskActivityEntry item={item} profiles={employees} showStatus/>);
  expect(screen.getByText("Заявка создана")).toBeInTheDocument();
  expect(screen.getByText("К выполнению")).toBeInTheDocument();
  expect(screen.getByText("Создатель:")).toBeInTheDocument();
  expect(screen.getByText("Никита Алексеев")).toBeInTheDocument();
  expect(container.querySelector("dl")).toBeNull();
  expect(container.querySelector("img")).toBeNull();
  expect(screen.queryByText("Сотрудник не указан")).not.toBeInTheDocument();
 });
 it("omits absent authors and empty detail values, but keeps false and zero",()=>{
  const item:ActivityTimelineEntry={
   ...activity("to_do","to_do"),action:"update",actor_id:null,
   details:{payload:{
    reason:" ",comment:"",slot_ids:[],notes:null,description:[],
    category_id:{},stylist_required:false,requested_photos:0,
   }},
  };
  render(<TaskActivityEntry item={item} profiles={employees} showStatus/>);
  for(const absent of ["Сотрудник не указан","Автор:","Причина:","Комментарий:","Фото:","Описание:","Заметки:","Категория:"]){
   expect(screen.queryByText(absent)).not.toBeInTheDocument();
  }
  expect(screen.getByText("Нужен стилист:")).toBeInTheDocument();
  expect(screen.getByText("Нет")).toBeInTheDocument();
  expect(screen.getByText("Кол-во фото:")).toBeInTheDocument();
  expect(screen.getByText("0")).toBeInTheDocument();
 });
 it("lists only known uploaders without avatars and retains a photo count",()=>{
  const photo=(id:string,actor_id:string|null):ActivityTimelineEntry=>({
   id,actor_id,action:"asset_version",source:"event",status:"in_progress",
   details:null,created_at:"2026-11-20T09:00:00Z",
  });
  const uploads=[photo("a","creator"),photo("b","designer"),photo("c",null)];
  const item:ActivityTimelineEntry={
   ...photo("group",null),action:"photo_upload_group",groupedUploads:uploads,
  };
  const {container}=render(<TaskActivityEntry item={item} profiles={employees} showStatus/>);
  expect(screen.getByText("Загружены фотографии")).toBeInTheDocument();
  expect(screen.getByText("Загрузили:")).toBeInTheDocument();
  expect(screen.getByText("Никита Алексеев, Дизайнер")).toBeInTheDocument();
  expect(screen.getByText("Фотографий:")).toBeInTheDocument();
  expect(screen.getByText("3")).toBeInTheDocument();
  expect(container.querySelector("img")).toBeNull();
 });
 it("hides unresolved employee identifiers instead of printing raw UUIDs",()=>{
  const missing="01234567-89ab-4cde-8f01-23456789abcd";
  const item:ActivityTimelineEntry={
   ...activity("to_do","to_do"),action:"assign",actor_id:null,
   details:{payload:{creator_id:missing,designer_id:"designer"}},
  };
  render(<TaskActivityEntry item={item} profiles={employees} showStatus/>);
  expect(screen.queryByText(missing)).not.toBeInTheDocument();
  expect(screen.queryByText("Креатор:")).not.toBeInTheDocument();
  expect(screen.getByText("Дизайнер:")).toBeInTheDocument();
  expect(screen.getByText("Дизайнер")).toBeInTheDocument();
 });
 it("names version reselection without claiming a new photo upload",()=>{
  const item:ActivityTimelineEntry={
   ...activity("review","review"),action:"asset_version",
   details:{mode:"reselect",version:1},
  };
  render(<TaskActivityEntry item={item} profiles={employees} showStatus/>);
  expect(screen.getByText("Выбрана предыдущая версия фотографии")).toBeInTheDocument();
  expect(screen.queryByText("Загружена версия фотографии")).not.toBeInTheDocument();
  expect(screen.getByText("Версия:")).toBeInTheDocument();
 });
 it("renders profile names instead of UUIDs in assignment fields when available",()=>{
  const item:ActivityTimelineEntry={
   ...activity("to_do","to_do"),action:"assign",actor_id:null,
   details:{payload:{creator_id:"creator",designer_id:"designer",stylist_id:null}},
  };
  render(<TaskActivityEntry item={item} profiles={employees} showStatus/>);
  expect(screen.getByText("Никита Алексеев")).toBeInTheDocument();
  expect(screen.getByText("Дизайнер:")).toBeInTheDocument();
  expect(screen.queryByText("creator")).not.toBeInTheDocument();
  expect(screen.queryByText("Стилист:")).not.toBeInTheDocument();
 });
});
