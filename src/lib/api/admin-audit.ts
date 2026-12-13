import {gateway} from "../local-client";
export type AdminAuditItem={revision:string;created_at:string;action:string;subject:string|null};
export type AdminAuditPage={configuration_revision:string;items:AdminAuditItem[];next_before_revision:string|null};
export const listAdminAudit=(before_revision:string|null=null)=>gateway<AdminAuditPage>("crm_admin_audit_list",{before_revision});
const labels:Readonly<Record<string,string>>={
 "role.create":"Создание роли","role.rename":"Переименование роли","e1.task_grant.set":"Изменение разрешения",
 "org.unit.save":"Изменение подразделения или команды","employee.role.set":"Назначение роли",
 "employee.create":"Создание сотрудника","employee.active.set":"Изменение активности сотрудника",
 "employee.profile.set":"Изменение профиля сотрудника","employee.security.lock":"Блокировка входа","employee.security.unlock":"Разблокировка входа",
 "employee.security.password_reset":"Сброс пароля сотрудника","crm.global_override.set":"Персональное глобальное разрешение",
 "admin.employee_scope.set":"Область делегирования","admin.employee_name.set":"Делегированное изменение ФИО",
 "crm.board_acl.profile.save":"Разрешения профиля Canvas","crm.board_acl.version.save":"Разрешения этапов, полей и переходов",
 "process.draft.save":"Сохранение процесса","process.publish":"Публикация процесса","transition.access.set":"Изменение доступа к переходу",
 "e1.membership.set":"Изменение членства",
 "transition.rules.set":"Изменение правил перехода",
 "board.save":"Сохранение доски",
 "board.display.set":"Изменение отображения доски",
 "board.audience.set":"Изменение аудитории доски",
 "board.shared_view.save":"Сохранение общего представления",
 "board.shared_view.archive":"Архивирование общего представления",
 "system.module.set":"Изменение доступности модуля",
 "system.settings.save":"Изменение системных настроек",
 "wip.rule.save":"Сохранение правила WIP",
};
export function adminAuditLabel(action:string):string{return Object.hasOwn(labels,action)?labels[action]!:"Другое изменение конфигурации";}
