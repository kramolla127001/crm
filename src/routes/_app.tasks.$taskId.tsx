import { createFileRoute, redirect } from "@tanstack/react-router";
import { TASK_STATUSES, type TaskAction, type TaskStatus } from "@/lib/types";

const actionNames:Record<TaskAction,string>={
 change_status:"Изменить статус",
 claim:"Взять задачу",claim_stylist:"Взять стилизацию",claim_design:"Взять дизайн",set_stylist:"Передать стилистам",route_styling:"Передать в очередь стилистов",finish_stylist:"Завершить стилизацию",
 submit_ai:"Отправить на проверку",stylist_review:"Подтвердить фото (стилист)",approve_ai:"Утвердить AI",reject_ai:"Вернуть выбранные фото",
 start_test:"Начать тестирование",finish_test:"Завершить тестирование",update_testing_notes:"Сохранить текст тестирования",assign:"Назначить исполнителя",
 submit_design:"Отправить дизайн на проверку",approve_design:"Утвердить дизайн",reject_design:"Доработать дизайн",
 update:"Изменить заявку",deadline:"Изменить дедлайн",edit_dates:"Редактировать фактическую дату",cancel:"Отменить заявку"
};
export const Route=createFileRoute("/_app/tasks/$taskId")({
 beforeLoad:()=>{throw redirect({to:"/requests",replace:true});},
 validateSearch:(search:Record<string,unknown>):{action?:TaskAction|undefined;status_target?:TaskStatus|undefined}=>({
  action:typeof search["action"]==="string" && search["action"] in actionNames
   ? search["action"] as TaskAction : undefined,
  status_target:typeof search["status_target"]==="string" &&
   TASK_STATUSES.includes(search["status_target"] as TaskStatus)
   ? search["status_target"] as TaskStatus : undefined,
 }),
 head:()=>({meta:[
  {title:"Заявка — Контент-продакшн CRM"},
  {name:"description",content:"Карточка заявки: сведения, материалы, согласование, результаты и история."},
  {property:"og:title",content:"Заявка — Контент-продакшн CRM"},
  {property:"og:description",content:"Карточка заявки на AI-контент."},
  {property:"og:type",content:"website"},
  {name:"twitter:card",content:"summary"},
 ]}),
 component:()=>null,
});
