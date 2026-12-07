-- E1.1 CANDIDATE. NOT a Supabase migration; do not apply to a cloud project.
-- Review, isolated replay, generate a real migration with CLI and approval first.
-- Requires the existing CRM roles, profiles, permissions, tasks and local_actor.
-- Additive only; no existing grants, roles, auth functions or task data modified.
BEGIN;

-- Restore supported operation definitions only. This never grants a role access.
INSERT INTO public.app_permissions(key,label,group_name) VALUES
  ('ai.approve', 'Утверждать AI', 'AI-контент'),
  ('ai.reject', 'Возвращать AI на доработку', 'AI-контент'),
  ('ai.submit', 'Отправлять AI на проверку', 'AI-контент'),
  ('analytics.rejections', 'Смотреть статистику правок', 'Аналитика'),
  ('analytics.view', 'Смотреть аналитику', 'Аналитика'),
  ('catalog.create', 'Создавать товары', 'Товары'),
  ('catalog.delete', 'Удалять товары', 'Товары'),
  ('catalog.edit', 'Редактировать товары и менять активность', 'Товары'),
  ('catalog.view', 'Просматривать товары', 'Товары'),
  ('categories.create', 'Создавать категории заявок', 'Категории заявок'),
  ('categories.delete', 'Удалять категории из справочника', 'Категории заявок'),
  ('categories.edit_deadline', 'Изменять норматив категории', 'Категории заявок'),
  ('categories.edit_description', 'Изменять описание категории', 'Категории заявок'),
  ('categories.edit_instructions', 'Изменять инструкцию категории', 'Категории заявок'),
  ('categories.edit_name', 'Изменять название категории', 'Категории заявок'),
  ('categories.edit_route', 'Изменять маршрут категории', 'Категории заявок'),
  ('categories.manage', 'Управлять категориями', 'Управление'),
  ('categories.set_active', 'Активировать и отключать категории', 'Категории заявок'),
  ('categories.view', 'Просматривать категории', 'Управление'),
  ('comments.view', 'Читать внутренние комментарии', 'Обсуждения и история'),
  ('comments.write', 'Писать внутренние комментарии', 'Обсуждения и история'),
  ('design.approve', 'Утверждать дизайн', 'Дизайн'),
  ('design.claim', 'Брать заявку из очереди дизайнеров', 'Дизайн'),
  ('design.reject', 'Возвращать дизайн на доработку', 'Дизайн'),
  ('design.submit', 'Отправлять результат дизайна', 'Дизайн'),
  ('employees.manage', 'Управлять сотрудниками', 'Управление'),
  ('employees.manage_sales', 'Управлять менеджерами продаж', 'Управление'),
  ('files.upload_ai', 'Загружать AI-изображения', 'Материалы'),
  ('files.upload_design', 'Загружать дизайн', 'Материалы'),
  ('files.upload_manager', 'Загружать референсы менеджера', 'Материалы'),
  ('files.upload_stylist', 'Загружать референсы стилиста', 'Материалы'),
  ('files.upload_test', 'Загружать скриншоты теста', 'Материалы'),
  ('files.use_stylist_library', 'Использовать библиотеку фотографий Supabase', 'Материалы'),
  ('files.view_approved', 'Видеть утверждённые результаты', 'Материалы'),
  ('files.view_design', 'Видеть согласованный AI и свой дизайн', 'Материалы'),
  ('files.view_internal', 'Видеть внутренние материалы', 'Материалы'),
  ('files.view_versions', 'Просматривать историю версий', 'Материалы'),
  ('history.view', 'Просматривать историю', 'Обсуждения и история'),
  ('logs.view', 'Просматривать логи заявки', 'Обсуждения и история'),
  ('profile.change_password', 'Менять свой пароль', 'Личный кабинет'),
  ('profile.edit_self', 'Редактировать свои данные: ФИО и Telegram', 'Личный кабинет'),
  ('requests.transition', 'Выполнять переходы заявок', 'Заявки'),
  ('review.view', 'Просматривать замечания к материалам', 'Обсуждения и история'),
  ('security.unlock_accounts', 'Снимать блокировку входа сотрудника', 'Безопасность'),
  ('staff.view', 'Просматривать сотрудников', 'Управление'),
  ('storage.manage', 'Добавлять файлы и создавать папки в хранилище', 'Хранилище'),
  ('storage.view', 'Просматривать раздел «Хранилище»', 'Хранилище'),
  ('styling.claim', 'Брать заявку из очереди стилистов', 'Стилизация'),
  ('styling.claim_review', 'Назначать себя стилистом свободной AI-проверки', 'Стилизация и проверка'),
  ('styling.finish', 'Завершать стилизацию', 'Стилизация'),
  ('styling.request', 'Запрашивать стилизацию', 'Стилизация'),
  ('styling.review', 'Утверждать AI-изображения как стилист', 'Стилизация'),
  ('tasks.add_manager', 'Добавление менеджера в заявку', 'Заявки · Назначения'),
  ('tasks.assign', 'Назначать исполнителей', 'Заявки'),
  ('tasks.assign_creator', 'Назначать и переназначать креатора', 'Заявки · Назначения'),
  ('tasks.assign_designer', 'Назначать и переназначать дизайнера', 'Заявки · Назначения'),
  ('tasks.assign_manager', 'Назначать и переназначать ответственного менеджера', 'Заявки · Назначения'),
  ('tasks.assign_stylist', 'Назначать и переназначать стилиста', 'Заявки · Назначения'),
  ('tasks.cancel_all', 'Отменять любые заявки', 'Заявки'),
  ('tasks.cancel_own', 'Отменять свои заявки', 'Заявки'),
  ('tasks.claim', 'Брать заявку в работу', 'Заявки'),
  ('tasks.create', 'Создавать заявки', 'Заявки'),
  ('tasks.deadline', 'Изменять дедлайны', 'Заявки'),
  ('tasks.delete', 'Безвозвратно удалять заявки', 'Заявки'),
  ('tasks.edit_all', 'Редактировать любые заявки', 'Заявки'),
  ('tasks.edit_article', 'Изменять артикул заявки', 'Заявки · Поля'),
  ('tasks.edit_completion_date', 'Изменять дату завершения работы', 'Заявки · Даты'),
  ('tasks.edit_dates', 'Редактировать фактические даты работы и завершения', 'Заявки'),
  ('tasks.edit_description', 'Изменять описание заявки', 'Заявки · Поля'),
  ('tasks.edit_own', 'Редактировать свои заявки', 'Заявки'),
  ('tasks.edit_priority', 'Изменять приоритет заявки', 'Заявки · Поля'),
  ('tasks.edit_product_url', 'Изменять ссылку на товар', 'Заявки · Поля'),
  ('tasks.edit_start_date', 'Изменять дату начала работы', 'Заявки · Даты'),
  ('tasks.flag', 'Отмечать задачи и снимать отметки', 'Заявки'),
  ('tasks.status_override', 'Менять статус заявки на любой этап', 'Заявки'),
  ('tasks.view_all', 'Смотреть все заявки', 'Заявки'),
  ('tasks.view_design', 'Смотреть заявки на дизайн', 'Заявки'),
  ('tasks.view_details', 'Просматривать карточку заявки, сведения о сотрудниках и даты', 'Заявки · Просмотр'),
  ('tasks.view_own', 'Смотреть свои заявки', 'Заявки'),
  ('tasks.view_queue', 'Просматривать свободные заявки своего этапа', 'Заявки · Просмотр'),
  ('tasks.view_styling_pipeline', 'Просматривать этап Стилизация и его завершённые циклы', 'Заявки · Просмотр'),
  ('testing.finish', 'Вносить CTR и завершать тест', 'Тестирование'),
  ('testing.start', 'Начинать тестирование', 'Тестирование'),
  ('workflow.override', 'Работать вместо назначенного исполнителя', 'Заявки')
ON CONFLICT (key) DO NOTHING;

-- Staging grants must not be visible to legacy unscoped authorization.
-- The old public.app_role_permissions table is deliberately untouched.
CREATE TABLE private.e1_role_permissions (
 role_slug text NOT NULL REFERENCES public.app_roles(slug) ON DELETE CASCADE,
 permission_key text NOT NULL REFERENCES public.app_permissions(key) ON DELETE RESTRICT,
 PRIMARY KEY(role_slug,permission_key)
);
ALTER TABLE private.e1_role_permissions ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE private.e1_role_permissions FROM PUBLIC,anon,authenticated,service_role;

-- One explicit scope per role+permission; more than one scope is an OR.
-- No scope rows are seeded. Existing unscoped grants do not imply access to tasks.
-- 'created' and 'assigned' deliberately remain separate pending owner review.
-- 'all' is limited to the present single-organization model, not multi-tenancy.
CREATE TABLE private.e1_task_permission_scopes (
  role_slug text NOT NULL,
  permission_key text NOT NULL,
  scope text NOT NULL CHECK (scope IN ('created','assigned','all')),
  PRIMARY KEY (role_slug,permission_key,scope),
  FOREIGN KEY (role_slug,permission_key)
    REFERENCES private.e1_role_permissions(role_slug,permission_key) ON DELETE CASCADE
);
ALTER TABLE private.e1_task_permission_scopes ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE private.e1_task_permission_scopes FROM PUBLIC,anon,authenticated,service_role;

-- Internal SECURITY INVOKER helpers. Existing owner-controlled RPCs would call
-- them later, after review. No new public endpoint; no caller-supplied actor ID.
-- Each evaluation resolves the current session, including revocation/locks,
-- and current role/grant records. No role-name bypass, even for superuser.
-- For task operations use the scoped helper, NOT this operation-only check.
CREATE FUNCTION private.e1_has_explicit_permission(p_token text,p_key text)
RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $e1$
  SELECT EXISTS (
    SELECT 1
    FROM public.profiles AS p
    JOIN public.app_roles AS r ON r.slug=p.role AND r.active
    JOIN private.e1_role_permissions AS rp ON rp.role_slug=r.slug
    JOIN public.app_permissions AS perm ON perm.key=rp.permission_key
    WHERE p.id=private.local_actor(p_token) AND p.active
      AND perm.key=p_key
  );
$e1$;
REVOKE ALL ON FUNCTION private.e1_has_explicit_permission(text,text)
  FROM PUBLIC,anon,authenticated,service_role;

-- Only the persisted task relationship and stored scope can satisfy a check.
-- Missing task, missing scope, missing grant, unknown key or session deny.
-- Does not authorize a state transition, a field write or media access alone:
-- these require their own constraints and checks in the calling transaction.
CREATE FUNCTION private.e1_has_task_permission(p_token text,p_key text,p_task uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $e1$
  SELECT EXISTS (
    SELECT 1
    FROM public.profiles AS p
    JOIN public.app_roles AS r ON r.slug=p.role AND r.active
    JOIN private.e1_role_permissions AS rp ON rp.role_slug=r.slug
    JOIN public.app_permissions AS perm ON perm.key=rp.permission_key
    JOIN private.e1_task_permission_scopes AS s
      ON s.role_slug=rp.role_slug AND s.permission_key=rp.permission_key
    JOIN public.tasks AS t ON t.id=p_task
    WHERE p.id=private.local_actor(p_token) AND p.active
      AND perm.key=p_key
      AND (
        s.scope='all'
        OR (s.scope='created' AND t.created_by=p.id)
        OR (s.scope='assigned' AND p.id IN
          (t.manager_id,t.secondary_manager_id,t.creator_id,t.stylist_id,t.designer_id))
      )
  );
$e1$;
REVOKE ALL ON FUNCTION private.e1_has_task_permission(text,text,uuid)
  FROM PUBLIC,anon,authenticated,service_role;

COMMIT;
