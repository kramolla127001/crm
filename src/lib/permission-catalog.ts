/** Transitional permission registry for E1.1.
 * Sources: production app_permissions metadata (79 keys), and the four
 * catalog keys defined by 20261205100000_catalog_permissions.sql, plus canonical request transition, completion and WIP permissions.
 * This is a catalog, NOT a role assignment, session, or authorization grant.
 * Legacy permission names are preserved while processes become configurable.
 * Never infer access from role names; use server-validated effective grants.
 */
export const PERMISSION_CATALOG = [
  {"key":"ai.approve","label":"Утверждать AI","group":"AI-контент"},
  {"key":"ai.reject","label":"Возвращать AI на доработку","group":"AI-контент"},
  {"key":"ai.submit","label":"Отправлять AI на проверку","group":"AI-контент"},
  {"key":"analytics.canonical_view","label":"Просматривать универсальную агрегированную аналитику","group":"Аналитика"},
  {"key":"analytics.publish_dashboards","label":"Публиковать общие дашборды","group":"Аналитика"},
  {"key":"analytics.publish_reports","label":"Публиковать общие отчёты","group":"Аналитика"},
  {"key":"analytics.rejections","label":"Смотреть статистику правок","group":"Аналитика"},
  {"key":"analytics.view","label":"Смотреть аналитику","group":"Аналитика"},
  {"key":"catalog.create","label":"Создавать товары","group":"Товары"},
  {"key":"catalog.delete","label":"Удалять товары","group":"Товары"},
  {"key":"catalog.edit","label":"Редактировать товары и менять активность","group":"Товары"},
  {"key":"catalog.view","label":"Просматривать товары","group":"Товары"},
  {"key":"categories.create","label":"Создавать категории заявок","group":"Категории заявок"},
  {"key":"categories.delete","label":"Удалять категории из справочника","group":"Категории заявок"},
  {"key":"categories.edit_deadline","label":"Изменять норматив категории","group":"Категории заявок"},
  {"key":"categories.edit_description","label":"Изменять описание категории","group":"Категории заявок"},
  {"key":"categories.edit_instructions","label":"Изменять инструкцию категории","group":"Категории заявок"},
  {"key":"categories.edit_name","label":"Изменять название категории","group":"Категории заявок"},
  {"key":"categories.edit_route","label":"Изменять маршрут категории","group":"Категории заявок"},
  {"key":"categories.manage","label":"Управлять категориями","group":"Управление"},
  {"key":"categories.set_active","label":"Активировать и отключать категории","group":"Категории заявок"},
  {"key":"categories.view","label":"Просматривать категории","group":"Управление"},
  {"key":"comments.view","label":"Читать внутренние комментарии","group":"Обсуждения и история"},
  {"key":"comments.write","label":"Писать внутренние комментарии","group":"Обсуждения и история"},
  {"key":"design.approve","label":"Утверждать дизайн","group":"Дизайн"},
  {"key":"design.claim","label":"Брать заявку из очереди дизайнеров","group":"Дизайн"},
  {"key":"design.reject","label":"Возвращать дизайн на доработку","group":"Дизайн"},
  {"key":"design.submit","label":"Отправлять результат дизайна","group":"Дизайн"},
  {"key":"employees.manage","label":"Управлять сотрудниками","group":"Управление"},
  {"key":"employees.manage_sales","label":"Управлять менеджерами продаж","group":"Управление"},
  {"key":"files.upload_ai","label":"Загружать AI-изображения","group":"Материалы"},
  {"key":"files.upload_design","label":"Загружать дизайн","group":"Материалы"},
  {"key":"files.upload_manager","label":"Загружать референсы менеджера","group":"Материалы"},
  {"key":"files.upload_stylist","label":"Загружать референсы стилиста","group":"Материалы"},
  {"key":"files.upload_test","label":"Загружать скриншоты теста","group":"Материалы"},
  {"key":"files.use_stylist_library","label":"Использовать библиотеку фотографий Supabase","group":"Материалы"},
  {"key":"files.view_approved","label":"Видеть утверждённые результаты","group":"Материалы"},
  {"key":"files.view_design","label":"Видеть согласованный AI и свой дизайн","group":"Материалы"},
  {"key":"files.view_internal","label":"Видеть внутренние материалы","group":"Материалы"},
  {"key":"files.view_versions","label":"Просматривать историю версий","group":"Материалы"},
  {"key":"history.view","label":"Просматривать историю","group":"Обсуждения и история"},
  {"key":"logs.view","label":"Просматривать логи заявки","group":"Обсуждения и история"},
  {"key":"profile.change_password","label":"Менять свой пароль","group":"Личный кабинет"},
  {"key":"profile.edit_self","label":"Редактировать свои данные: ФИО и Telegram","group":"Личный кабинет"},
  {"key":"requests.approve_transition","label":"Подтверждать выполнение перехода как ответственный","group":"Заявки"},
  {"key":"requests.edit_fields","label":"Изменять пользовательские поля заявки","group":"Заявки"},
  {"key":"requests.transition","label":"Выполнять переходы заявок","group":"Заявки"},
  {"key":"requests.wip_audit_view","label":"Просматривать журнал превышений WIP","group":"Заявки"},
  {"key":"requests.wip_override","label":"Превышать WIP-лимиты с указанием причины","group":"Заявки"},
  {"key":"review.view","label":"Просматривать замечания к материалам","group":"Обсуждения и история"},
  {"key":"security.unlock_accounts","label":"Снимать блокировку входа сотрудника","group":"Безопасность"},
  {"key":"staff.view","label":"Просматривать сотрудников","group":"Управление"},
  {"key":"storage.manage","label":"Добавлять файлы и создавать папки в хранилище","group":"Хранилище"},
  {"key":"storage.view","label":"Просматривать раздел «Хранилище»","group":"Хранилище"},
  {"key":"styling.claim","label":"Брать заявку из очереди стилистов","group":"Стилизация"},
  {"key":"styling.claim_review","label":"Назначать себя стилистом свободной AI-проверки","group":"Стилизация и проверка"},
  {"key":"styling.finish","label":"Завершать стилизацию","group":"Стилизация"},
  {"key":"styling.request","label":"Запрашивать стилизацию","group":"Стилизация"},
  {"key":"styling.review","label":"Утверждать AI-изображения как стилист","group":"Стилизация"},
  {"key":"tasks.add_manager","label":"Добавление менеджера в заявку","group":"Заявки · Назначения"},
  {"key":"tasks.assign","label":"Назначать исполнителей","group":"Заявки"},
  {"key":"tasks.assign_creator","label":"Назначать и переназначать креатора","group":"Заявки · Назначения"},
  {"key":"tasks.assign_designer","label":"Назначать и переназначать дизайнера","group":"Заявки · Назначения"},
  {"key":"tasks.assign_manager","label":"Назначать и переназначать ответственного менеджера","group":"Заявки · Назначения"},
  {"key":"tasks.assign_stylist","label":"Назначать и переназначать стилиста","group":"Заявки · Назначения"},
  {"key":"tasks.cancel_all","label":"Отменять любые заявки","group":"Заявки"},
  {"key":"tasks.cancel_own","label":"Отменять свои заявки","group":"Заявки"},
  {"key":"tasks.claim","label":"Брать заявку в работу","group":"Заявки"},
  {"key":"tasks.create","label":"Создавать заявки","group":"Заявки"},
  {"key":"tasks.deadline","label":"Изменять дедлайны","group":"Заявки"},
  {"key":"tasks.delete","label":"Безвозвратно удалять заявки","group":"Заявки"},
  {"key":"tasks.edit_all","label":"Редактировать любые заявки","group":"Заявки"},
  {"key":"tasks.edit_article","label":"Изменять артикул заявки","group":"Заявки · Поля"},
  {"key":"tasks.edit_completion_date","label":"Изменять дату завершения работы","group":"Заявки · Даты"},
  {"key":"tasks.edit_dates","label":"Редактировать фактические даты работы и завершения","group":"Заявки"},
  {"key":"tasks.edit_description","label":"Изменять описание заявки","group":"Заявки · Поля"},
  {"key":"tasks.edit_own","label":"Редактировать свои заявки","group":"Заявки"},
  {"key":"tasks.edit_priority","label":"Изменять приоритет заявки","group":"Заявки · Поля"},
  {"key":"tasks.edit_product_url","label":"Изменять ссылку на товар","group":"Заявки · Поля"},
  {"key":"tasks.edit_start_date","label":"Изменять дату начала работы","group":"Заявки · Даты"},
  {"key":"tasks.flag","label":"Отмечать задачи и снимать отметки","group":"Заявки"},
  {"key":"tasks.status_override","label":"Менять статус заявки на любой этап","group":"Заявки"},
  {"key":"tasks.view_all","label":"Смотреть все заявки","group":"Заявки"},
  {"key":"tasks.view_design","label":"Смотреть заявки на дизайн","group":"Заявки"},
  {"key":"tasks.view_details","label":"Просматривать карточку заявки, сведения о сотрудниках и даты","group":"Заявки · Просмотр"},
  {"key":"tasks.view_own","label":"Смотреть свои заявки","group":"Заявки"},
  {"key":"tasks.view_queue","label":"Просматривать свободные заявки своего этапа","group":"Заявки · Просмотр"},
  {"key":"tasks.view_styling_pipeline","label":"Просматривать этап Стилизация и его завершённые циклы","group":"Заявки · Просмотр"},
  {"key":"testing.finish","label":"Вносить CTR и завершать тест","group":"Тестирование"},
  {"key":"testing.start","label":"Начинать тестирование","group":"Тестирование"},
  {"key":"workflow.override","label":"Работать вместо назначенного исполнителя","group":"Заявки"},
] as const;

export type PermissionKey = (typeof PERMISSION_CATALOG)[number]["key"];
const registeredKeys: ReadonlySet<string> = new Set(PERMISSION_CATALOG.map(item => item.key));

export function isRegisteredPermission(key: string): key is PermissionKey {
  return registeredKeys.has(key);
}

/** E1 contract only: grants must be materialized by the server, including any
 * administrative capabilities. Both activation flags must be verified there.
 * Do not substitute this for server-side enforcement or the legacy UI helper
 * until backend parity and scoped authorization have been implemented.
 */
export type EffectivePermissionContext = Readonly<{
  accountActive: boolean;
  roleActive: boolean;
  permissions: readonly string[];
}>;

export function hasExplicitPermission(
  context: EffectivePermissionContext | null | undefined,
  key: string,
): boolean {
  return context?.accountActive === true && context.roleActive === true &&
    isRegisteredPermission(key) && context.permissions.includes(key);
}
