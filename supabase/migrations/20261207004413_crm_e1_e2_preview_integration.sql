BEGIN;
-- Integration package from pinned Git commit 1d096e5e728b90adb64a033e419460095a3ead76.
-- Candidate bundle, not an applied migration. Transactional application only.
-- Existing business records, old roles, existing owner and legacy grants unchanged.
-- No data migration. No fixture users or tokens. The owner binding below is
-- deliberate: exactly one existing active unlocked superuser, no fallback.
DO $precheck$
BEGIN
 IF current_user <> 'postgres' THEN RAISE EXCEPTION 'Database owner required'; END IF;
 IF EXISTS(SELECT 1 FROM pg_tables WHERE schemaname='private' AND (tablename LIKE 'e1\_%' ESCAPE '\' OR tablename LIKE 'crm\_%' ESCAPE '\'))
 THEN RAISE EXCEPTION 'Target schema already contains E1/E2 objects'; END IF;
 IF (SELECT count(*) FROM public.profiles p JOIN public.app_roles r ON r.slug=p.role JOIN public.app_users u ON u.id=p.id
 WHERE p.role='superuser' AND p.active AND r.active AND NOT u.locked_permanently AND (u.locked_until IS NULL OR u.locked_until<=now()))<>1
 THEN RAISE EXCEPTION 'Expected exactly one eligible owner'; END IF;
 IF EXISTS(SELECT 1 FROM public.app_role_permissions) THEN RAISE EXCEPTION 'Legacy grants must be empty for staged Preview rollout'; END IF;
END $precheck$;

-- SOURCE permission-core.candidate.sql (blob 732644e22bda76010d7dd75560ccf0bbabf259fb)
-- E1.1 CANDIDATE. NOT a Supabase migration; do not apply to a cloud project.
-- Review, isolated replay, generate a real migration with CLI and approval first.
-- Requires the existing CRM roles, profiles, permissions, tasks and local_actor.
-- Additive only; no existing grants, roles, auth functions or task data modified.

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

-- SOURCE permission-scopes-extended.candidate.sql (blob b955806d294013960ae65b1edad983cd4671c46e)
-- E1.1 EXTENDED SCOPE CANDIDATE. Apply only after permission-core.candidate.sql
-- in a disposable test DB. No cloud migration, grants or backfill.
CREATE TABLE private.e1_departments (
 id uuid PRIMARY KEY, name text NOT NULL CHECK (btrim(name)<>''), active boolean NOT NULL DEFAULT true
);
CREATE TABLE private.e1_teams (
 id uuid PRIMARY KEY, department_id uuid NOT NULL REFERENCES private.e1_departments(id),
 name text NOT NULL CHECK (btrim(name)<>''), active boolean NOT NULL DEFAULT true,
 UNIQUE(id,department_id)
);
CREATE TABLE private.e1_department_members (
 department_id uuid NOT NULL REFERENCES private.e1_departments(id),
 user_id uuid NOT NULL REFERENCES public.profiles(id),
 active boolean NOT NULL DEFAULT true, PRIMARY KEY(department_id,user_id)
);
CREATE TABLE private.e1_team_members (
 team_id uuid NOT NULL REFERENCES private.e1_teams(id),
 user_id uuid NOT NULL REFERENCES public.profiles(id),
 active boolean NOT NULL DEFAULT true, PRIMARY KEY(team_id,user_id)
);
-- Stable process identities, NOT board identities or workflow versions.
-- E1.2/E2 must adopt these identities or migrate to the canonical process
-- registry before rollout. No duplicate permanent process catalog.
CREATE TABLE private.e1_processes (
 id uuid PRIMARY KEY, name text NOT NULL CHECK (btrim(name)<>''), active boolean NOT NULL DEFAULT true
);
-- Exactly one current organizational/process context per canonical task.
-- No context is inferred from initiator, assignee, role or board membership.
CREATE TABLE private.e1_task_context (
 task_id uuid PRIMARY KEY REFERENCES public.tasks(id) ON DELETE CASCADE,
 department_id uuid REFERENCES private.e1_departments(id),
 team_id uuid,
 process_id uuid REFERENCES private.e1_processes(id),
 CHECK (team_id IS NULL OR department_id IS NOT NULL),
 FOREIGN KEY(team_id,department_id) REFERENCES private.e1_teams(id,department_id)
);
ALTER TABLE private.e1_task_permission_scopes
 DROP CONSTRAINT e1_task_permission_scopes_scope_check;
ALTER TABLE private.e1_task_permission_scopes
 ADD CONSTRAINT e1_task_permission_scopes_scope_check
 CHECK (scope IN ('created','assigned','team','department','process','all'));
-- A process scope never means every process. Explicit selected process IDs
-- belong to one role and one permission. Deleting its grant cascades safely.
CREATE TABLE private.e1_task_permission_processes (
 role_slug text NOT NULL,
 permission_key text NOT NULL,
 scope text NOT NULL DEFAULT 'process' CHECK(scope='process'),
 process_id uuid NOT NULL REFERENCES private.e1_processes(id),
 PRIMARY KEY(role_slug,permission_key,process_id),
 FOREIGN KEY(role_slug,permission_key,scope)
   REFERENCES private.e1_task_permission_scopes(role_slug,permission_key,scope) ON DELETE CASCADE
);
ALTER TABLE private.e1_departments ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.e1_teams ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.e1_department_members ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.e1_team_members ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.e1_processes ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.e1_task_context ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.e1_task_permission_processes ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE private.e1_departments,private.e1_teams,
 private.e1_department_members,private.e1_team_members,private.e1_processes,
 private.e1_task_context,private.e1_task_permission_processes
 FROM PUBLIC,anon,authenticated,service_role;

-- Scopes within one operation are an OR. Team membership does not
-- implicitly grant department access. No user-supplied scope or context.
-- This is an internal check, never sufficient on its own for mutation.
CREATE OR REPLACE FUNCTION private.e1_has_task_permission(p_token text,p_key text,p_task uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $e1$
 SELECT EXISTS (
   SELECT 1
   FROM public.profiles p
   JOIN public.app_roles r ON r.slug=p.role AND r.active
   JOIN private.e1_role_permissions rp ON rp.role_slug=r.slug
   JOIN public.app_permissions perm ON perm.key=rp.permission_key
   JOIN private.e1_task_permission_scopes s
     ON s.role_slug=rp.role_slug AND s.permission_key=rp.permission_key
   JOIN public.tasks t ON t.id=p_task
   LEFT JOIN private.e1_task_context c ON c.task_id=t.id
   WHERE p.id=private.local_actor(p_token) AND p.active AND perm.key=p_key
   AND (
     s.scope='all'
     OR (s.scope='created' AND t.created_by=p.id)
     OR (s.scope='assigned' AND p.id IN
       (t.manager_id,t.secondary_manager_id,t.creator_id,t.stylist_id,t.designer_id))
     OR (s.scope='team' AND EXISTS (
       SELECT 1 FROM private.e1_team_members m
       JOIN private.e1_teams tm ON tm.id=m.team_id AND tm.active
       JOIN private.e1_departments d ON d.id=tm.department_id AND d.active
       WHERE m.team_id=c.team_id AND m.user_id=p.id AND m.active
     ))
     OR (s.scope='department' AND EXISTS (
       SELECT 1 FROM private.e1_department_members m
       JOIN private.e1_departments d ON d.id=m.department_id AND d.active
       WHERE m.department_id=c.department_id AND m.user_id=p.id AND m.active
     ))
     OR (s.scope='process' AND EXISTS (
       SELECT 1 FROM private.e1_task_permission_processes g
       JOIN private.e1_processes pr ON pr.id=g.process_id AND pr.active
       WHERE g.role_slug=rp.role_slug AND g.permission_key=rp.permission_key
         AND g.process_id=c.process_id
     ))
   )
 );
$e1$;
REVOKE ALL ON FUNCTION private.e1_has_task_permission(text,text,uuid)
 FROM PUBLIC,anon,authenticated,service_role;

-- SOURCE permission-admin.candidate.sql (blob a0a94d0337710bed6b2868bd5cdd561388634758)
-- E1.1 administration candidate; disposable SQL tests only.
-- Do not apply to a cloud project. Existing authorization paths unchanged.
-- No owner binding, grant, membership or organization data is seeded.

-- Separate protected owner identity. Binding is a deliberate database-owner
-- bootstrap operation, not a permission assignable from the CRM interface.
CREATE TABLE private.e1_admin_state (
 singleton boolean PRIMARY KEY DEFAULT true CHECK(singleton),
 owner_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE RESTRICT,
 revision bigint NOT NULL DEFAULT 0 CHECK(revision>=0)
);
CREATE TABLE private.e1_admin_audit (
 id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 actor_id uuid NOT NULL,
 revision bigint NOT NULL UNIQUE,
 action text NOT NULL,
 subject text NOT NULL,
 previous jsonb NOT NULL,
 current_value jsonb NOT NULL,
 created_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE private.e1_admin_state ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.e1_admin_audit ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE private.e1_admin_state,private.e1_admin_audit FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON SEQUENCE private.e1_admin_audit_id_seq FROM PUBLIC,anon,authenticated,service_role;

-- Lock the configuration revision and re-resolve the current session.
-- Preserve the existing protected superuser bootstrap while E1 is staged.
-- Do not expose this internal SECURITY INVOKER helper as an RPC.
CREATE FUNCTION private.e1_admin_guard(p_token text,p_expected_revision bigint)
RETURNS uuid LANGUAGE plpgsql SECURITY INVOKER SET search_path=''
AS $e1$
DECLARE
 v_state private.e1_admin_state%ROWTYPE;
 v_actor uuid;
BEGIN
 SELECT * INTO v_state FROM private.e1_admin_state WHERE singleton FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'E1 owner not configured' USING errcode='42501'; END IF;
 v_actor:=private.local_actor(p_token);
 IF v_actor IS NULL OR v_actor<>v_state.owner_id OR NOT EXISTS (
   SELECT 1 FROM public.profiles p JOIN public.app_roles r ON r.slug=p.role
   WHERE p.id=v_actor AND p.active AND r.active AND r.slug='superuser'
 ) THEN RAISE EXCEPTION 'Owner authorization required' USING errcode='42501'; END IF;
 IF p_expected_revision IS DISTINCT FROM v_state.revision THEN
   RAISE EXCEPTION 'Configuration revision conflict' USING errcode='40001';
 END IF;
 RETURN v_actor;
END;
$e1$;
REVOKE ALL ON FUNCTION private.e1_admin_guard(text,bigint) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION private.e1_admin_record(p_actor uuid,p_action text,p_subject text,p_previous jsonb,p_current jsonb)
RETURNS bigint LANGUAGE plpgsql SECURITY INVOKER SET search_path=''
AS $e1$
DECLARE v_revision bigint;
BEGIN
 UPDATE private.e1_admin_state SET revision=revision+1 WHERE singleton RETURNING revision INTO STRICT v_revision;
 INSERT INTO private.e1_admin_audit(actor_id,revision,action,subject,previous,current_value)
 VALUES(p_actor,v_revision,p_action,p_subject,p_previous,p_current);
 RETURN v_revision;
END;
$e1$;
REVOKE ALL ON FUNCTION private.e1_admin_record(uuid,text,text,jsonb,jsonb) FROM PUBLIC,anon,authenticated,service_role;

-- First vertical slice: task capabilities plus scoped creation and transitions.
-- Empty scopes revoke the grant; process requires a nonempty explicit selection.
-- No automatic business-role creation/activation or broad/security grants.
-- Future operation registry must classify scope and protected capabilities.
CREATE FUNCTION private.e1_admin_set_task_grant(
 p_token text,p_expected_revision bigint,p_role text,p_key text,
 p_scopes text[],p_processes uuid[]
) RETURNS bigint LANGUAGE plpgsql SECURITY INVOKER SET search_path=''
AS $e1$
DECLARE
 v_actor uuid;
 v_scopes text[];
 v_processes uuid[];
 v_old jsonb;
 v_new jsonb;
BEGIN
 v_actor:=private.e1_admin_guard(p_token,p_expected_revision);
 IF p_role IS NULL OR p_role IN ('superuser','pending') OR NOT EXISTS (
  SELECT 1 FROM public.app_roles r WHERE r.slug=p_role AND NOT r.is_system
 ) THEN RAISE EXCEPTION 'Protected or unknown role' USING errcode='42501'; END IF;
 -- Lock target role to serialize concurrent E1 changes with legacy role edits.
 PERFORM 1 FROM public.app_roles r WHERE r.slug=p_role AND NOT r.is_system FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Role changed' USING errcode='40001'; END IF;
 IF p_key IS NULL OR NOT (p_key=ANY(ARRAY['tasks.view_details','tasks.edit_article','tasks.edit_description','tasks.edit_priority','tasks.edit_product_url','tasks.create','requests.transition']))
 OR NOT EXISTS(SELECT 1 FROM public.app_permissions WHERE key=p_key) THEN
  RAISE EXCEPTION 'Unsupported scoped operation' USING errcode='22023';
 END IF;
 IF p_scopes IS NULL OR p_processes IS NULL OR array_position(p_scopes,NULL) IS NOT NULL
 OR array_position(p_processes,NULL) IS NOT NULL
 OR EXISTS(SELECT 1 FROM unnest(p_scopes) s WHERE s NOT IN ('created','assigned','team','department','process','all')) THEN
  RAISE EXCEPTION 'Invalid scope selection' USING errcode='22023';
 END IF;
 IF p_key='tasks.create' AND 'assigned'=ANY(p_scopes) THEN RAISE EXCEPTION 'Assignment scope is invalid for creation' USING errcode='22023'; END IF;
 SELECT coalesce(array_agg(DISTINCT s ORDER BY s),ARRAY[]::text[]) INTO v_scopes FROM unnest(p_scopes) s;
 SELECT coalesce(array_agg(DISTINCT p ORDER BY p),ARRAY[]::uuid[]) INTO v_processes FROM unnest(p_processes) p;
 IF ('process'=ANY(v_scopes)) IS DISTINCT FROM (cardinality(v_processes)>0)
 OR EXISTS(SELECT 1 FROM unnest(v_processes) p WHERE NOT EXISTS(
  SELECT 1 FROM private.e1_processes pr WHERE pr.id=p AND pr.active
 )) THEN RAISE EXCEPTION 'Invalid process selection' USING errcode='22023'; END IF;
 SELECT jsonb_build_object(
  'granted',EXISTS(SELECT 1 FROM private.e1_role_permissions WHERE role_slug=p_role AND permission_key=p_key),
  'scopes',coalesce((SELECT jsonb_agg(scope ORDER BY scope) FROM private.e1_task_permission_scopes WHERE role_slug=p_role AND permission_key=p_key),'[]'::jsonb),
  'processes',coalesce((SELECT jsonb_agg(process_id ORDER BY process_id) FROM private.e1_task_permission_processes WHERE role_slug=p_role AND permission_key=p_key),'[]'::jsonb)
 ) INTO v_old;
 -- Delete/recreate this operation only. FK cascades remove previous scope data.
 -- The E1 grant table is isolated from legacy unscoped authorization.
 -- Do not enable cloud endpoints until the adapter and replay are validated.
 DELETE FROM private.e1_role_permissions WHERE role_slug=p_role AND permission_key=p_key;
 IF cardinality(v_scopes)>0 THEN
  INSERT INTO private.e1_role_permissions(role_slug,permission_key) VALUES(p_role,p_key);
  INSERT INTO private.e1_task_permission_scopes(role_slug,permission_key,scope)
   SELECT p_role,p_key,s FROM unnest(v_scopes) s;
  INSERT INTO private.e1_task_permission_processes(role_slug,permission_key,process_id)
   SELECT p_role,p_key,p FROM unnest(v_processes) p;
 END IF;
 v_new:=jsonb_build_object('granted',cardinality(v_scopes)>0,'scopes',to_jsonb(v_scopes),'processes',to_jsonb(v_processes));
 RETURN private.e1_admin_record(v_actor,'e1.task_grant.set',p_role||':'||p_key,v_old,v_new);
END;
$e1$;
REVOKE ALL ON FUNCTION private.e1_admin_set_task_grant(text,bigint,text,text,text[],uuid[]) FROM PUBLIC,anon,authenticated,service_role;

-- Membership is explicit, never inferred from role or team/department relation.
-- Deactivation retains the record and history. No role/account activation here.
CREATE FUNCTION private.e1_admin_set_membership(
 p_token text,p_expected_revision bigint,p_kind text,p_unit uuid,p_user uuid,p_active boolean
) RETURNS bigint LANGUAGE plpgsql SECURITY INVOKER SET search_path=''
AS $e1$
DECLARE v_actor uuid; v_old boolean;
BEGIN
 v_actor:=private.e1_admin_guard(p_token,p_expected_revision);
 IF p_active IS NULL OR p_user IS NULL OR p_unit IS NULL OR NOT EXISTS(SELECT 1 FROM public.profiles WHERE id=p_user)
 THEN RAISE EXCEPTION 'Invalid membership' USING errcode='22023'; END IF;
 IF p_kind='team' THEN
  IF NOT EXISTS(SELECT 1 FROM private.e1_teams t JOIN private.e1_departments d ON d.id=t.department_id
   WHERE t.id=p_unit AND (NOT p_active OR (t.active AND d.active))) THEN RAISE EXCEPTION 'Invalid team' USING errcode='22023'; END IF;
  SELECT active INTO v_old FROM private.e1_team_members WHERE team_id=p_unit AND user_id=p_user;
  INSERT INTO private.e1_team_members(team_id,user_id,active) VALUES(p_unit,p_user,p_active)
   ON CONFLICT(team_id,user_id) DO UPDATE SET active=EXCLUDED.active;
 ELSIF p_kind='department' THEN
  IF NOT EXISTS(SELECT 1 FROM private.e1_departments WHERE id=p_unit AND (NOT p_active OR active))
   THEN RAISE EXCEPTION 'Invalid department' USING errcode='22023'; END IF;
  SELECT active INTO v_old FROM private.e1_department_members WHERE department_id=p_unit AND user_id=p_user;
  INSERT INTO private.e1_department_members(department_id,user_id,active) VALUES(p_unit,p_user,p_active)
   ON CONFLICT(department_id,user_id) DO UPDATE SET active=EXCLUDED.active;
 ELSE RAISE EXCEPTION 'Invalid membership kind' USING errcode='22023';
 END IF;
 RETURN private.e1_admin_record(v_actor,'e1.membership.set',p_kind||':'||p_unit::text||':'||p_user::text,
  jsonb_build_object('active',v_old),jsonb_build_object('active',p_active));
END;
$e1$;
REVOKE ALL ON FUNCTION private.e1_admin_set_membership(text,bigint,text,uuid,uuid,boolean) FROM PUBLIC,anon,authenticated,service_role;

-- SOURCE task-summary.candidate.sql (blob cce81364b53eba4062d3bc8427dbfa60fc0e2989)
-- E1 read-only RPC candidate; not an applied migration.
-- Requires permission-core, extended scopes and protected administration.
-- The service-only RPC uses the established custom CRM session, not auth.uid().
-- SECURITY DEFINER is necessary here to read private grants and RLS-protected
-- tasks without granting service_role access to the private authorization tables.
CREATE FUNCTION public.local_e1_task_summary(p_token text,p_task uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $e1$
DECLARE v_result jsonb;
BEGIN
 IF private.local_actor(p_token) IS NULL THEN
  RAISE EXCEPTION 'Session expired' USING errcode='28000';
 END IF;
 -- Return the same error for an inaccessible or missing task. No row existence
 -- disclosure. Explicit projection: no descriptions, files, people or PII.
 SELECT jsonb_build_object('id',t.id,'number',t.number::text,'status',t.status)
 INTO v_result
 FROM public.tasks t
 WHERE t.id=p_task AND private.e1_has_task_permission(p_token,'tasks.view_details',t.id);
 IF v_result IS NULL THEN RAISE EXCEPTION 'Task access denied' USING errcode='42501'; END IF;
 RETURN v_result;
END;
$e1$;
REVOKE ALL ON FUNCTION public.local_e1_task_summary(text,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_e1_task_summary(text,uuid) TO service_role;

-- SOURCE clean-requests.candidate.sql (blob 873a42caf72ce11f4950a68cf73d523709b29362)
-- E1.2 clean data model candidate; only for isolated replay, not cloud.
-- No migration of old task IDs, status values, board requests or grants.
-- Reuse E1 identity, organization, permission and stable process registries.
CREATE TABLE private.crm_process_versions (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 process_id uuid NOT NULL REFERENCES private.e1_processes(id),
 version_no integer NOT NULL CHECK(version_no>0),
 published_at timestamptz,
 UNIQUE(process_id,version_no),
 UNIQUE(id,process_id)
);
CREATE TABLE private.crm_process_stages (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 version_id uuid NOT NULL REFERENCES private.crm_process_versions(id),
 name text NOT NULL CHECK(length(btrim(name)) BETWEEN 1 AND 120),
 position integer NOT NULL CHECK(position>=0),
 is_initial boolean NOT NULL DEFAULT false,
 is_terminal boolean NOT NULL DEFAULT false,
 CHECK(NOT (is_initial AND is_terminal)),
 UNIQUE(id,version_id), UNIQUE(version_id,position)
);
CREATE UNIQUE INDEX crm_process_one_initial ON private.crm_process_stages(version_id) WHERE is_initial;
CREATE TABLE private.crm_requests (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 number bigint GENERATED ALWAYS AS IDENTITY UNIQUE,
 title text NOT NULL CHECK(length(btrim(title)) BETWEEN 1 AND 200),
 description text NOT NULL DEFAULT '' CHECK(length(description)<=20000),
 priority text NOT NULL DEFAULT 'normal' CHECK(priority IN ('low','normal','high','urgent')),
 created_by uuid NOT NULL REFERENCES public.profiles(id),
 process_id uuid NOT NULL REFERENCES private.e1_processes(id),
 version_id uuid NOT NULL,
 stage_id uuid NOT NULL,
 department_id uuid REFERENCES private.e1_departments(id),
 team_id uuid,
 revision bigint NOT NULL DEFAULT 0 CHECK(revision>=0),
 created_at timestamptz NOT NULL DEFAULT now(),
 updated_at timestamptz NOT NULL DEFAULT now(),
 CHECK(team_id IS NULL OR department_id IS NOT NULL),
 FOREIGN KEY(team_id,department_id) REFERENCES private.e1_teams(id,department_id),
 FOREIGN KEY(version_id,process_id) REFERENCES private.crm_process_versions(id,process_id),
 FOREIGN KEY(stage_id,version_id) REFERENCES private.crm_process_stages(id,version_id)
);
-- Participant is a resource relationship, not a security role.
CREATE TABLE private.crm_request_participants (
 request_id uuid NOT NULL REFERENCES private.crm_requests(id),
 user_id uuid NOT NULL REFERENCES public.profiles(id),
 PRIMARY KEY(request_id,user_id)
);
CREATE INDEX crm_request_participants_user ON private.crm_request_participants(user_id,request_id);
CREATE INDEX crm_requests_process_stage ON private.crm_requests(process_id,stage_id);
CREATE INDEX crm_requests_department ON private.crm_requests(department_id);
CREATE INDEX crm_requests_team ON private.crm_requests(team_id);
CREATE TABLE private.crm_request_events (
 id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 request_id uuid NOT NULL REFERENCES private.crm_requests(id),
 actor_id uuid NOT NULL REFERENCES public.profiles(id),
 revision bigint NOT NULL CHECK(revision>=0),
 action text NOT NULL,
 changed_fields jsonb NOT NULL,
 created_at timestamptz NOT NULL DEFAULT now(),
 UNIQUE(request_id,revision)
);
ALTER TABLE private.crm_process_versions ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.crm_process_stages ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.crm_requests ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.crm_request_participants ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.crm_request_events ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE private.crm_process_versions,private.crm_process_stages,private.crm_requests,
 private.crm_request_participants,private.crm_request_events FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON SEQUENCE private.crm_requests_number_seq,private.crm_request_events_id_seq
 FROM PUBLIC,anon,authenticated,service_role;

-- Published definitions cannot be altered through this candidate.
-- E2 will add protected publication and transition graph validation.
CREATE FUNCTION private.crm_guard_published_definition()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path=''
AS $f$
BEGIN
 IF TG_TABLE_NAME='crm_process_versions' THEN
  IF OLD.published_at IS NOT NULL THEN
   RAISE EXCEPTION 'Published version immutable' USING errcode='55000';
  END IF;
 ELSE
  -- Lock version rows to serialize stage changes with future publication.
  IF TG_OP<>'INSERT' THEN
   PERFORM 1 FROM private.crm_process_versions WHERE id=OLD.version_id FOR UPDATE;
   IF EXISTS(SELECT 1 FROM private.crm_process_versions WHERE id=OLD.version_id AND published_at IS NOT NULL)
   THEN RAISE EXCEPTION 'Published stage immutable' USING errcode='55000'; END IF;
  END IF;
  IF TG_OP<>'DELETE' THEN
   PERFORM 1 FROM private.crm_process_versions WHERE id=NEW.version_id FOR UPDATE;
   IF EXISTS(SELECT 1 FROM private.crm_process_versions WHERE id=NEW.version_id AND published_at IS NOT NULL)
   THEN RAISE EXCEPTION 'Published stage immutable' USING errcode='55000'; END IF;
  END IF;
 END IF;
 IF TG_OP='DELETE' THEN RETURN OLD; END IF;
 RETURN NEW;
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_guard_published_definition() FROM PUBLIC,anon,authenticated,service_role;
CREATE TRIGGER crm_version_immutable BEFORE UPDATE OR DELETE ON private.crm_process_versions
 FOR EACH ROW EXECUTE FUNCTION private.crm_guard_published_definition();
CREATE TRIGGER crm_stage_immutable BEFORE INSERT OR UPDATE OR DELETE ON private.crm_process_stages
 FOR EACH ROW EXECUTE FUNCTION private.crm_guard_published_definition();

-- Same six explicit scopes, now bound to the single target request model.
CREATE FUNCTION private.crm_has_request_permission(p_token text,p_key text,p_request uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $f$
 SELECT EXISTS(
  SELECT 1 FROM public.profiles p
  JOIN public.app_roles r ON r.slug=p.role AND r.active
  JOIN private.e1_role_permissions rp ON rp.role_slug=r.slug
  JOIN public.app_permissions perm ON perm.key=rp.permission_key
  JOIN private.e1_task_permission_scopes s ON s.role_slug=rp.role_slug AND s.permission_key=rp.permission_key
  JOIN private.crm_requests q ON q.id=p_request
  WHERE p.id=private.local_actor(p_token) AND p.active AND perm.key=p_key
   AND (s.scope='all'
    OR (s.scope='created' AND q.created_by=p.id)
    OR (s.scope='assigned' AND EXISTS(SELECT 1 FROM private.crm_request_participants x WHERE x.request_id=q.id AND x.user_id=p.id))
    OR (s.scope='team' AND EXISTS(
     SELECT 1 FROM private.e1_team_members m
     JOIN private.e1_teams tm ON tm.id=m.team_id AND tm.active
     JOIN private.e1_departments d ON d.id=tm.department_id AND d.active
     WHERE m.team_id=q.team_id AND m.user_id=p.id AND m.active))
    OR (s.scope='department' AND EXISTS(
     SELECT 1 FROM private.e1_department_members m
     JOIN private.e1_departments d ON d.id=m.department_id AND d.active
     WHERE m.department_id=q.department_id AND m.user_id=p.id AND m.active))
    OR (s.scope='process' AND EXISTS(
     SELECT 1 FROM private.e1_task_permission_processes g
     JOIN private.e1_processes pr ON pr.id=g.process_id AND pr.active
     WHERE g.role_slug=rp.role_slug AND g.permission_key=rp.permission_key AND g.process_id=q.process_id))
   )
 );
$f$;
REVOKE ALL ON FUNCTION private.crm_has_request_permission(text,text,uuid) FROM PUBLIC,anon,authenticated,service_role;

-- First two operations on the target model; no legacy endpoint fallback.
CREATE FUNCTION public.local_crm_request_summary(p_token text,p_request uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v jsonb;
BEGIN
 IF private.local_actor(p_token) IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 SELECT jsonb_build_object('id',q.id,'number',q.number::text,'title',q.title,
  'process_id',q.process_id,'version_id',q.version_id,'stage_id',q.stage_id,'revision',q.revision::text)
 INTO v FROM private.crm_requests q
 WHERE q.id=p_request AND private.crm_has_request_permission(p_token,'tasks.view_details',q.id);
 IF v IS NULL THEN RAISE EXCEPTION 'Request access denied' USING errcode='42501'; END IF;
 RETURN v;
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_request_summary(text,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_request_summary(text,uuid) TO service_role;

-- Typed, fixed field mutation. No dynamic SQL or client-supplied permission.
-- Serialize with E1 administration via singleton lock; other future security
-- mutations must adopt the same locking protocol before rollout.
CREATE FUNCTION public.local_crm_request_edit_description(
 p_token text,p_request uuid,p_expected_revision bigint,p_description text
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_actor uuid; v_request private.crm_requests%ROWTYPE; v_revision bigint;
BEGIN
 PERFORM 1 FROM private.e1_admin_state WHERE singleton FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Authorization not configured' USING errcode='42501'; END IF;
 v_actor:=private.local_actor(p_token);
 IF v_actor IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 SELECT * INTO v_request FROM private.crm_requests WHERE id=p_request FOR UPDATE;
 IF NOT FOUND OR NOT private.crm_has_request_permission(p_token,'tasks.edit_description',p_request)
 THEN RAISE EXCEPTION 'Request access denied' USING errcode='42501'; END IF;
 IF p_expected_revision IS DISTINCT FROM v_request.revision THEN RAISE EXCEPTION 'Revision conflict' USING errcode='40001'; END IF;
 IF NOT EXISTS(SELECT 1 FROM private.crm_process_stages s JOIN private.crm_process_versions v ON v.id=s.version_id
  WHERE s.id=v_request.stage_id AND v.id=v_request.version_id AND NOT s.is_terminal AND v.published_at IS NOT NULL)
 THEN RAISE EXCEPTION 'Request is not editable' USING errcode='55000'; END IF;
 IF p_description IS NULL OR length(p_description)>20000 THEN RAISE EXCEPTION 'Invalid description' USING errcode='22023'; END IF;
 IF p_description IS NOT DISTINCT FROM v_request.description THEN
  RETURN jsonb_build_object('id',p_request,'revision',v_request.revision::text,'changed',false);
 END IF;
 UPDATE private.crm_requests SET description=p_description,revision=revision+1,updated_at=clock_timestamp()
 WHERE id=p_request RETURNING revision INTO v_revision;
 -- Audit which field changed, without duplicating possibly sensitive content.
 INSERT INTO private.crm_request_events(request_id,actor_id,revision,action,changed_fields)
 VALUES(p_request,v_actor,v_revision,'request.description.updated',jsonb_build_array('description'));
 RETURN jsonb_build_object('id',p_request,'revision',v_revision::text,'changed',true);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_request_edit_description(text,uuid,bigint,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_request_edit_description(text,uuid,bigint,text) TO service_role;

-- SOURCE workflow-lifecycle.candidate.sql (blob a6cf3ffea065156d88eac2f3662713eaad3c81ad)
-- E2 workflow graph and lifecycle candidate. Disposable replay only.
-- requests.transition is registered in the shared permission-core catalog.
CREATE TABLE private.crm_process_transitions (
 version_id uuid NOT NULL REFERENCES private.crm_process_versions(id),
 from_stage_id uuid NOT NULL,
 to_stage_id uuid NOT NULL,
 PRIMARY KEY(version_id,from_stage_id,to_stage_id),
 CHECK(from_stage_id<>to_stage_id),
 FOREIGN KEY(from_stage_id,version_id) REFERENCES private.crm_process_stages(id,version_id),
 FOREIGN KEY(to_stage_id,version_id) REFERENCES private.crm_process_stages(id,version_id)
);
ALTER TABLE private.crm_process_transitions ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE private.crm_process_transitions FROM PUBLIC,anon,authenticated,service_role;
CREATE TRIGGER crm_transition_immutable BEFORE INSERT OR UPDATE OR DELETE ON private.crm_process_transitions
 FOR EACH ROW EXECUTE FUNCTION private.crm_guard_published_definition();

CREATE FUNCTION private.crm_validate_process_graph(p_version uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $f$
 WITH RECURSIVE
 stages AS (SELECT id,is_initial,is_terminal FROM private.crm_process_stages WHERE version_id=p_version),
 edges AS (SELECT from_stage_id, to_stage_id FROM private.crm_process_transitions WHERE version_id=p_version),
 reachable(id) AS (
   SELECT id FROM stages WHERE is_initial
   UNION
   SELECT e.to_stage_id FROM edges e JOIN reachable r ON r.id=e.from_stage_id
 ),
 finishable(id) AS (
   SELECT id FROM stages WHERE is_terminal
   UNION
   SELECT e.from_stage_id FROM edges e JOIN finishable f ON f.id=e.to_stage_id
 )
 SELECT (SELECT count(*) FROM stages) BETWEEN 2 AND 32
 AND (SELECT count(*) FROM stages WHERE is_initial)=1
 AND EXISTS(SELECT 1 FROM stages WHERE is_terminal)
 AND NOT EXISTS(SELECT 1 FROM edges e JOIN stages s ON s.id=e.from_stage_id WHERE s.is_terminal)
 AND NOT EXISTS(SELECT id FROM stages EXCEPT SELECT id FROM reachable)
 AND NOT EXISTS(SELECT id FROM stages EXCEPT SELECT id FROM finishable);
$f$;
REVOKE ALL ON FUNCTION private.crm_validate_process_graph(uuid) FROM PUBLIC,anon,authenticated,service_role;

-- Owner publication path: lock the common admin row before process/version.
-- This guard also applies to direct database publication, including fixtures.
CREATE FUNCTION private.crm_guard_graph_publication()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path=''
AS $f$
BEGIN
 IF TG_OP='INSERT' THEN
  IF NEW.published_at IS NOT NULL THEN
   RAISE EXCEPTION 'Create draft before publication' USING errcode='55000';
  END IF;
 ELSIF OLD.published_at IS NULL AND NEW.published_at IS NOT NULL THEN
  IF NOT private.crm_validate_process_graph(NEW.id) THEN
   RAISE EXCEPTION 'Invalid process graph' USING errcode='22023';
  END IF;
 END IF;
 RETURN NEW;
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_guard_graph_publication() FROM PUBLIC,anon,authenticated,service_role;
CREATE TRIGGER crm_graph_publish BEFORE INSERT OR UPDATE ON private.crm_process_versions
 FOR EACH ROW EXECUTE FUNCTION private.crm_guard_graph_publication();

-- New requests use only the highest published version. Older requests stay
-- pinned; no cross-version move or implicit upgrade. No automatic seeding.
CREATE FUNCTION public.local_crm_publish_process(p_token text,p_expected_revision bigint,p_version uuid)
RETURNS bigint LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_actor uuid; v_version private.crm_process_versions%ROWTYPE;
BEGIN
 v_actor:=private.e1_admin_guard(p_token,p_expected_revision);
 SELECT * INTO v_version FROM private.crm_process_versions WHERE id=p_version FOR UPDATE;
 IF NOT FOUND OR v_version.published_at IS NOT NULL THEN
  RAISE EXCEPTION 'Draft unavailable' USING errcode='55000';
 END IF;
 IF NOT EXISTS(SELECT 1 FROM private.e1_processes WHERE id=v_version.process_id AND active)
 THEN RAISE EXCEPTION 'Inactive process' USING errcode='55000'; END IF;
 IF EXISTS(SELECT 1 FROM private.crm_process_versions WHERE process_id=v_version.process_id
    AND published_at IS NOT NULL AND version_no>=v_version.version_no)
 THEN RAISE EXCEPTION 'Version must increase' USING errcode='55000'; END IF;
 UPDATE private.crm_process_versions SET published_at=clock_timestamp() WHERE id=p_version;
 RETURN private.e1_admin_record(v_actor,'process.publish',p_version::text,
 jsonb_build_object('published',false),jsonb_build_object('published',true,'version_no',v_version.version_no));
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_publish_process(text,bigint,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_publish_process(text,bigint,uuid) TO service_role;

-- Explicit creation scope checked against prospective persisted context.
-- assigned is inapplicable before a request exists; created author is actor.
CREATE FUNCTION private.crm_may_create_request(p_token text,p_process uuid,p_department uuid,p_team uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $f$
 SELECT EXISTS(
  SELECT 1 FROM public.profiles p
  JOIN public.app_roles r ON r.slug=p.role AND r.active
  JOIN private.e1_role_permissions rp ON rp.role_slug=r.slug AND rp.permission_key='tasks.create'
  JOIN private.e1_task_permission_scopes s ON s.role_slug=rp.role_slug AND s.permission_key=rp.permission_key
  JOIN private.e1_processes pr ON pr.id=p_process AND pr.active
  WHERE p.id=private.local_actor(p_token) AND p.active
   AND (p_department IS NULL OR EXISTS(SELECT 1 FROM private.e1_departments d WHERE d.id=p_department AND d.active))
   AND (p_team IS NULL OR EXISTS(SELECT 1 FROM private.e1_teams t WHERE t.id=p_team AND t.department_id=p_department AND t.active))
   AND (
    s.scope='all'
    OR (s.scope='created' AND p_department IS NULL AND p_team IS NULL)
    OR (s.scope='department' AND EXISTS(SELECT 1 FROM private.e1_department_members m WHERE m.department_id=p_department AND m.user_id=p.id AND m.active))
    OR (s.scope='team' AND EXISTS(SELECT 1 FROM private.e1_team_members m WHERE m.team_id=p_team AND m.user_id=p.id AND m.active))
    OR (s.scope='process' AND EXISTS(SELECT 1 FROM private.e1_task_permission_processes g WHERE g.role_slug=rp.role_slug AND g.permission_key=rp.permission_key AND g.process_id=p_process))
   )
 );
$f$;
REVOKE ALL ON FUNCTION private.crm_may_create_request(text,uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION public.local_crm_request_create(p_token text,p_process uuid,p_department uuid,p_team uuid,p_title text,p_description text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_actor uuid; v_version uuid; v_stage uuid; v_request private.crm_requests%ROWTYPE;
BEGIN
 PERFORM 1 FROM private.e1_admin_state WHERE singleton FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Authorization not configured' USING errcode='42501'; END IF;
 v_actor:=private.local_actor(p_token);
 IF v_actor IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 IF NOT private.crm_may_create_request(p_token,p_process,p_department,p_team)
 THEN RAISE EXCEPTION 'Request creation denied' USING errcode='42501'; END IF;
 IF p_title IS NULL OR length(btrim(p_title)) NOT BETWEEN 1 AND 200
 OR p_description IS NULL OR length(p_description)>20000 THEN
  RAISE EXCEPTION 'Invalid request fields' USING errcode='22023';
 END IF;
 SELECT id INTO v_version FROM private.crm_process_versions
 WHERE process_id=p_process AND published_at IS NOT NULL ORDER BY version_no DESC LIMIT 1;
 SELECT id INTO v_stage FROM private.crm_process_stages WHERE version_id=v_version AND is_initial;
 IF v_stage IS NULL OR NOT private.crm_validate_process_graph(v_version)
 THEN RAISE EXCEPTION 'Process not ready' USING errcode='55000'; END IF;
 INSERT INTO private.crm_requests(title,description,created_by,process_id,version_id,stage_id,department_id,team_id)
 VALUES(btrim(p_title),p_description,v_actor,p_process,v_version,v_stage,p_department,p_team)
 RETURNING * INTO v_request;
 INSERT INTO private.crm_request_events(request_id,actor_id,revision,action,changed_fields)
 VALUES(v_request.id,v_actor,0,'request.created','["title","description","stage_id"]'::jsonb);
 RETURN jsonb_build_object('id',v_request.id,'number',v_request.number::text,'revision','0','stage_id',v_stage);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_request_create(text,uuid,uuid,uuid,text,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_request_create(text,uuid,uuid,uuid,text,text) TO service_role;

CREATE FUNCTION public.local_crm_request_transition(p_token text,p_request uuid,p_expected_revision bigint,p_to_stage uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_actor uuid; v_request private.crm_requests%ROWTYPE; v_revision bigint;
BEGIN
 PERFORM 1 FROM private.e1_admin_state WHERE singleton FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Authorization not configured' USING errcode='42501'; END IF;
 v_actor:=private.local_actor(p_token);
 IF v_actor IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 SELECT * INTO v_request FROM private.crm_requests WHERE id=p_request FOR UPDATE;
 IF NOT FOUND OR NOT private.crm_has_request_permission(p_token,'requests.transition',p_request)
 THEN RAISE EXCEPTION 'Request access denied' USING errcode='42501'; END IF;
 IF p_expected_revision IS DISTINCT FROM v_request.revision THEN RAISE EXCEPTION 'Revision conflict' USING errcode='40001'; END IF;
 IF NOT EXISTS(SELECT 1 FROM private.crm_process_versions v JOIN private.crm_process_transitions e ON e.version_id=v.id
 JOIN private.crm_process_stages s ON s.id=e.from_stage_id AND s.version_id=e.version_id
 WHERE v.id=v_request.version_id AND v.published_at IS NOT NULL AND NOT s.is_terminal
 AND e.from_stage_id=v_request.stage_id AND e.to_stage_id=p_to_stage)
 THEN RAISE EXCEPTION 'Transition unavailable' USING errcode='55000'; END IF;
 UPDATE private.crm_requests SET stage_id=p_to_stage,revision=revision+1,updated_at=clock_timestamp()
 WHERE id=p_request RETURNING revision INTO v_revision;
 INSERT INTO private.crm_request_events(request_id,actor_id,revision,action,changed_fields)
 VALUES(p_request,v_actor,v_revision,'request.transitioned',jsonb_build_object('from_stage_id',v_request.stage_id,'to_stage_id',p_to_stage));
 RETURN jsonb_build_object('id',p_request,'revision',v_revision::text,'stage_id',p_to_stage);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_request_transition(text,uuid,bigint,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_request_transition(text,uuid,bigint,uuid) TO service_role;

-- SOURCE workflow-transition-rules.candidate.sql (blob 209c086fad2d0dd9579019398005a9bec3994cee)
-- E2 transition-specific authorization and conditions; isolated candidate.
-- Each edge requires its own explicitly assigned role access, in addition
-- to the existing request-scoped requests.transition capability.
ALTER TABLE private.crm_process_transitions
 ADD COLUMN require_description boolean NOT NULL DEFAULT false,
 ADD COLUMN require_participant boolean NOT NULL DEFAULT false,
 ADD COLUMN require_confirmation boolean NOT NULL DEFAULT false;
CREATE TABLE private.crm_transition_role_grants (
 version_id uuid NOT NULL,
 from_stage_id uuid NOT NULL,
 to_stage_id uuid NOT NULL,
 role_slug text NOT NULL REFERENCES public.app_roles(slug) ON DELETE CASCADE,
 PRIMARY KEY(version_id,from_stage_id,to_stage_id,role_slug),
 FOREIGN KEY(version_id,from_stage_id,to_stage_id)
 REFERENCES private.crm_process_transitions(version_id,from_stage_id,to_stage_id)
);
ALTER TABLE private.crm_transition_role_grants ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE private.crm_transition_role_grants FROM PUBLIC,anon,authenticated,service_role;
-- Role grants are intentionally separate from immutable workflow topology.
-- Owner may revoke them for an already published process without republishing.
-- Conditions, however, belong to the immutable published version.

CREATE FUNCTION public.local_crm_transition_access_set(
 p_token text,p_expected_revision bigint,p_version uuid,p_from uuid,p_to uuid,p_roles text[]
) RETURNS bigint LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_actor uuid; v_old jsonb; v_roles text[];
BEGIN
 v_actor:=private.e1_admin_guard(p_token,p_expected_revision);
 IF NOT EXISTS(SELECT 1 FROM private.crm_process_transitions
 WHERE version_id=p_version AND from_stage_id=p_from AND to_stage_id=p_to)
 THEN RAISE EXCEPTION 'Unknown transition' USING errcode='22023'; END IF;
 IF p_roles IS NULL OR cardinality(p_roles)>256 OR array_position(p_roles,NULL) IS NOT NULL
 OR EXISTS(SELECT 1 FROM unnest(p_roles) s WHERE NOT EXISTS(
  SELECT 1 FROM public.app_roles r WHERE r.slug=s AND NOT r.is_system AND r.active))
 THEN RAISE EXCEPTION 'Invalid transition role selection' USING errcode='22023'; END IF;
 SELECT coalesce(array_agg(DISTINCT s ORDER BY s),ARRAY[]::text[]) INTO v_roles FROM unnest(p_roles) s;
 SELECT coalesce(jsonb_agg(role_slug ORDER BY role_slug),'[]'::jsonb) INTO v_old
 FROM private.crm_transition_role_grants WHERE version_id=p_version AND from_stage_id=p_from AND to_stage_id=p_to;
 DELETE FROM private.crm_transition_role_grants WHERE version_id=p_version AND from_stage_id=p_from AND to_stage_id=p_to;
 INSERT INTO private.crm_transition_role_grants(version_id,from_stage_id,to_stage_id,role_slug)
 SELECT p_version,p_from,p_to,s FROM unnest(v_roles) s;
 RETURN private.e1_admin_record(v_actor,'transition.access.set',p_version::text||':'||p_from::text||':'||p_to::text,v_old,to_jsonb(v_roles));
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_transition_access_set(text,bigint,uuid,uuid,uuid,text[]) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_transition_access_set(text,bigint,uuid,uuid,uuid,text[]) TO service_role;

-- Replace broad transition RPC with a fail-closed implementation.
-- A confirmation flag is explicit user intent, not extra authentication.
CREATE FUNCTION public.local_crm_request_transition_checked(
 p_token text,p_request uuid,p_expected_revision bigint,p_to_stage uuid,p_confirmed boolean
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_actor uuid; v_request private.crm_requests%ROWTYPE;
 v_edge private.crm_process_transitions%ROWTYPE; v_revision bigint;
BEGIN
 PERFORM 1 FROM private.e1_admin_state WHERE singleton FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Authorization not configured' USING errcode='42501'; END IF;
 v_actor:=private.local_actor(p_token);
 IF v_actor IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 SELECT * INTO v_request FROM private.crm_requests WHERE id=p_request FOR UPDATE;
 IF NOT FOUND OR NOT private.crm_has_request_permission(p_token,'requests.transition',p_request)
 THEN RAISE EXCEPTION 'Request access denied' USING errcode='42501'; END IF;
 IF p_expected_revision IS DISTINCT FROM v_request.revision THEN RAISE EXCEPTION 'Revision conflict' USING errcode='40001'; END IF;
 SELECT e.* INTO v_edge FROM private.crm_process_transitions e
 JOIN private.crm_process_versions v ON v.id=e.version_id
 JOIN private.crm_process_stages s ON s.id=e.from_stage_id AND s.version_id=e.version_id
 WHERE e.version_id=v_request.version_id AND v.published_at IS NOT NULL AND NOT s.is_terminal
 AND e.from_stage_id=v_request.stage_id AND e.to_stage_id=p_to_stage;
 IF NOT FOUND THEN RAISE EXCEPTION 'Transition unavailable' USING errcode='55000'; END IF;
 IF NOT EXISTS(SELECT 1 FROM private.crm_transition_role_grants g JOIN public.profiles p ON p.role=g.role_slug
 WHERE p.id=v_actor AND g.version_id=v_edge.version_id AND g.from_stage_id=v_edge.from_stage_id AND g.to_stage_id=v_edge.to_stage_id)
 THEN RAISE EXCEPTION 'Transition access denied' USING errcode='42501'; END IF;
 IF v_edge.require_description AND btrim(v_request.description)='' THEN
  RAISE EXCEPTION 'Description required' USING errcode='22023';
 END IF;
 IF v_edge.require_participant AND NOT EXISTS(
 SELECT 1 FROM private.crm_request_participants x JOIN public.profiles p ON p.id=x.user_id
 JOIN public.app_roles r ON r.slug=p.role AND r.active
 JOIN public.app_users u ON u.id=p.id
 WHERE x.request_id=p_request AND p.active AND NOT u.locked_permanently
 AND (u.locked_until IS NULL OR u.locked_until<=now()))
 THEN RAISE EXCEPTION 'Active participant required' USING errcode='22023'; END IF;
 IF v_edge.require_confirmation AND p_confirmed IS DISTINCT FROM true THEN
  RAISE EXCEPTION 'Confirmation required' USING errcode='22023';
 END IF;
 UPDATE private.crm_requests SET stage_id=p_to_stage,revision=revision+1,updated_at=clock_timestamp()
 WHERE id=p_request RETURNING revision INTO v_revision;
 INSERT INTO private.crm_request_events(request_id,actor_id,revision,action,changed_fields)
 VALUES(p_request,v_actor,v_revision,'request.transitioned',jsonb_build_object(
 'from_stage_id',v_request.stage_id,'to_stage_id',p_to_stage,'confirmed',v_edge.require_confirmation));
 RETURN jsonb_build_object('id',p_request,'revision',v_revision::text,'stage_id',p_to_stage);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_request_transition_checked(text,uuid,bigint,uuid,boolean) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_request_transition_checked(text,uuid,bigint,uuid,boolean) TO service_role;
-- Close the original broad RPC path entirely. No bypass through old signature.
DROP FUNCTION public.local_crm_request_transition(text,uuid,bigint,uuid);

-- SOURCE workflow-rule-editor.candidate.sql (blob b1df897784d89d24b5c446afe687c6dc87f49076)
-- Owner-only configuration of existing draft edges; isolated candidate.
CREATE FUNCTION public.local_crm_transition_rules_set(
 p_token text,p_expected_revision bigint,p_version uuid,p_from uuid,p_to uuid,
 p_require_description boolean,p_require_participant boolean,p_require_confirmation boolean
) RETURNS bigint LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_actor uuid; v_old jsonb; v_new jsonb; v_published timestamptz;
BEGIN
 v_actor:=private.e1_admin_guard(p_token,p_expected_revision);
 IF p_require_description IS NULL OR p_require_participant IS NULL OR p_require_confirmation IS NULL
 THEN RAISE EXCEPTION 'Invalid transition rules' USING errcode='22023'; END IF;
 SELECT published_at INTO v_published FROM private.crm_process_versions WHERE id=p_version FOR UPDATE;
 IF NOT FOUND OR v_published IS NOT NULL THEN RAISE EXCEPTION 'Draft unavailable' USING errcode='55000'; END IF;
 SELECT jsonb_build_object('require_description',require_description,'require_participant',require_participant,'require_confirmation',require_confirmation)
 INTO v_old FROM private.crm_process_transitions
 WHERE version_id=p_version AND from_stage_id=p_from AND to_stage_id=p_to FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Unknown transition' USING errcode='22023'; END IF;
 v_new:=jsonb_build_object('require_description',p_require_description,'require_participant',p_require_participant,'require_confirmation',p_require_confirmation);
 UPDATE private.crm_process_transitions SET require_description=p_require_description,
 require_participant=p_require_participant,require_confirmation=p_require_confirmation
 WHERE version_id=p_version AND from_stage_id=p_from AND to_stage_id=p_to;
 RETURN private.e1_admin_record(v_actor,'transition.rules.set',p_version::text||':'||p_from::text||':'||p_to::text,v_old,v_new);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_transition_rules_set(text,bigint,uuid,uuid,uuid,boolean,boolean,boolean) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_transition_rules_set(text,bigint,uuid,uuid,uuid,boolean,boolean,boolean) TO service_role;

-- SOURCE workflow-draft-editor.candidate.sql (blob 62170efdf52cacc89f8bd41ba5ea2b835fa87bca)
-- E2 protected full draft graph editor. Candidate for disposable replay only.
-- No data migration, production mutation or legacy endpoint fallback.
CREATE FUNCTION private.crm_graph_snapshot(p_version uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $f$
 SELECT jsonb_build_object(
  'process_id',v.process_id,'version_id',v.id,'version_no',v.version_no,
  'name',p.name,'published',v.published_at IS NOT NULL,
  'graph_valid',private.crm_validate_process_graph(v.id),
  'stages',coalesce((
   SELECT jsonb_agg(jsonb_build_object('id',s.id,'name',s.name,'is_initial',s.is_initial,
     'is_terminal',s.is_terminal) ORDER BY s.position)
   FROM private.crm_process_stages s WHERE s.version_id=v.id),'[]'::jsonb),
  'transitions',coalesce((
   SELECT jsonb_agg(jsonb_build_object(
    'from_stage_id',e.from_stage_id,'to_stage_id',e.to_stage_id,
    'require_description',e.require_description,'require_participant',e.require_participant,
    'require_confirmation',e.require_confirmation,'allowed_roles',coalesce((
     SELECT jsonb_agg(g.role_slug ORDER BY g.role_slug)
     FROM private.crm_transition_role_grants g WHERE g.version_id=e.version_id
      AND g.from_stage_id=e.from_stage_id AND g.to_stage_id=e.to_stage_id),'[]'::jsonb))
    ORDER BY e.from_stage_id,e.to_stage_id)
   FROM private.crm_process_transitions e WHERE e.version_id=v.id),'[]'::jsonb))
 FROM private.crm_process_versions v JOIN private.e1_processes p ON p.id=v.process_id
 WHERE v.id=p_version;
$f$;
REVOKE ALL ON FUNCTION private.crm_graph_snapshot(uuid) FROM PUBLIC,anon,authenticated,service_role;

-- Read-only owner editor contract. The admin lock serializes with graph and
-- access configuration changes, so snapshot and revision are consistent.
CREATE FUNCTION public.local_crm_process_editor_get(p_token text,p_version uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_revision bigint; v_graph jsonb;
BEGIN
 SELECT revision INTO v_revision FROM private.e1_admin_state WHERE singleton;
 PERFORM private.e1_admin_guard(p_token,v_revision);
 v_graph:=private.crm_graph_snapshot(p_version);
 IF v_graph IS NULL THEN RAISE EXCEPTION 'Process version unavailable' USING errcode='22023'; END IF;
 RETURN v_graph||jsonb_build_object('configuration_revision',v_revision::text);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_process_editor_get(text,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_process_editor_get(text,uuid) TO service_role;

-- New process: p_process/p_version NULL, p_name required.
-- New draft of existing process: p_process supplied, p_version/p_name NULL.
-- Replace existing draft: p_process and p_version supplied, p_name NULL.
-- Stage UUIDs supplied by editor are local to the selected draft; composite
-- FKs prevent cross-version edges. Save is a complete snapshot replacement,
-- including allowed_roles. Incomplete drafts may be saved, not published.
CREATE FUNCTION public.local_crm_process_draft_save(
 p_token text,p_expected_revision bigint,p_process uuid,p_version uuid,p_name text,p_graph jsonb
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE
 v_actor uuid; v_process uuid:=p_process; v_version uuid:=p_version;
 v_old jsonb:='null'::jsonb; v_new jsonb; v_revision bigint;
 v_no integer; v_published timestamptz;
 v_s jsonb; v_e jsonb; v_role jsonb; v_position integer:=0;
 v_uuid_pattern constant text:='^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$';
BEGIN
 v_actor:=private.e1_admin_guard(p_token,p_expected_revision);
 IF jsonb_typeof(p_graph) IS DISTINCT FROM 'object'
 OR pg_column_size(p_graph)>524288
 OR jsonb_typeof(p_graph->'stages') IS DISTINCT FROM 'array'
 OR jsonb_typeof(p_graph->'transitions') IS DISTINCT FROM 'array'
 OR (p_graph-ARRAY['stages','transitions'])<>'{}'::jsonb
 THEN RAISE EXCEPTION 'Invalid graph payload' USING errcode='22023'; END IF;
 IF jsonb_array_length(p_graph->'stages')>32 OR jsonb_array_length(p_graph->'transitions')>992
 THEN RAISE EXCEPTION 'Graph size limit exceeded' USING errcode='22023'; END IF;
 -- Validate types before casts; reject unknown fields rather than silently
 -- dropping a condition or interpreting a client-supplied authorization.
 FOR v_s IN SELECT value FROM jsonb_array_elements(p_graph->'stages') LOOP
  IF jsonb_typeof(v_s) IS DISTINCT FROM 'object'
   OR (v_s-ARRAY['id','name','is_initial','is_terminal'])<>'{}'::jsonb
   OR jsonb_typeof(v_s->'id') IS DISTINCT FROM 'string'
   OR (v_s->>'id') !~* v_uuid_pattern
   OR jsonb_typeof(v_s->'name') IS DISTINCT FROM 'string'
   OR length(btrim(v_s->>'name')) NOT BETWEEN 1 AND 120
   OR jsonb_typeof(v_s->'is_initial') IS DISTINCT FROM 'boolean'
   OR jsonb_typeof(v_s->'is_terminal') IS DISTINCT FROM 'boolean'
  THEN RAISE EXCEPTION 'Invalid stage' USING errcode='22023'; END IF;
 END LOOP;
 FOR v_e IN SELECT value FROM jsonb_array_elements(p_graph->'transitions') LOOP
  IF jsonb_typeof(v_e) IS DISTINCT FROM 'object'
   OR (v_e-ARRAY['from_stage_id','to_stage_id','require_description','require_participant','require_confirmation','allowed_roles'])<>'{}'::jsonb
   OR jsonb_typeof(v_e->'from_stage_id') IS DISTINCT FROM 'string'
   OR jsonb_typeof(v_e->'to_stage_id') IS DISTINCT FROM 'string'
   OR (v_e->>'from_stage_id') !~* v_uuid_pattern OR (v_e->>'to_stage_id') !~* v_uuid_pattern
   OR jsonb_typeof(v_e->'require_description') IS DISTINCT FROM 'boolean'
   OR jsonb_typeof(v_e->'require_participant') IS DISTINCT FROM 'boolean'
   OR jsonb_typeof(v_e->'require_confirmation') IS DISTINCT FROM 'boolean'
   OR jsonb_typeof(v_e->'allowed_roles') IS DISTINCT FROM 'array'
  THEN RAISE EXCEPTION 'Invalid transition' USING errcode='22023'; END IF;
  IF jsonb_array_length(v_e->'allowed_roles')>256 THEN RAISE EXCEPTION 'Too many roles' USING errcode='22023'; END IF;
  FOR v_role IN SELECT value FROM jsonb_array_elements(v_e->'allowed_roles') LOOP
   IF jsonb_typeof(v_role) IS DISTINCT FROM 'string'
   OR NOT EXISTS(SELECT 1 FROM public.app_roles r WHERE r.slug=v_role#>>'{}' AND r.active AND NOT r.is_system)
   THEN RAISE EXCEPTION 'Invalid transition role' USING errcode='22023'; END IF;
  END LOOP;
 END LOOP;

 IF v_process IS NULL THEN
  IF v_version IS NOT NULL OR p_name IS NULL OR length(btrim(p_name)) NOT BETWEEN 1 AND 120
  THEN RAISE EXCEPTION 'Invalid new process' USING errcode='22023'; END IF;
  v_process:=gen_random_uuid();
  INSERT INTO private.e1_processes(id,name) VALUES(v_process,btrim(p_name));
 ELSE
  IF p_name IS NOT NULL THEN RAISE EXCEPTION 'Process rename is a separate operation' USING errcode='22023'; END IF;
  PERFORM 1 FROM private.e1_processes WHERE id=v_process AND active FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Process unavailable' USING errcode='55000'; END IF;
 END IF;
 IF v_version IS NULL THEN
  SELECT coalesce(max(version_no),0)+1 INTO v_no FROM private.crm_process_versions WHERE process_id=v_process;
  INSERT INTO private.crm_process_versions(process_id,version_no) VALUES(v_process,v_no) RETURNING id INTO v_version;
 ELSE
  SELECT published_at INTO v_published FROM private.crm_process_versions
   WHERE id=v_version AND process_id=v_process FOR UPDATE;
  IF NOT FOUND OR v_published IS NOT NULL OR EXISTS(
   SELECT 1 FROM private.crm_requests WHERE version_id=v_version)
  THEN RAISE EXCEPTION 'Draft unavailable' USING errcode='55000'; END IF;
  v_old:=private.crm_graph_snapshot(v_version);
  -- Replace only this isolated draft. Any constraint failure rolls back the
  -- entire save, including deletions, grant changes and configuration audit.
  DELETE FROM private.crm_transition_role_grants WHERE version_id=v_version;
  DELETE FROM private.crm_process_transitions WHERE version_id=v_version;
  DELETE FROM private.crm_process_stages WHERE version_id=v_version;
 END IF;
 FOR v_s IN SELECT value FROM jsonb_array_elements(p_graph->'stages') LOOP
  INSERT INTO private.crm_process_stages(id,version_id,name,position,is_initial,is_terminal)
  VALUES((v_s->>'id')::uuid,v_version,btrim(v_s->>'name'),v_position,
   (v_s->>'is_initial')::boolean,(v_s->>'is_terminal')::boolean);
  v_position:=v_position+1;
 END LOOP;
 FOR v_e IN SELECT value FROM jsonb_array_elements(p_graph->'transitions') LOOP
  INSERT INTO private.crm_process_transitions(version_id,from_stage_id,to_stage_id,
   require_description,require_participant,require_confirmation)
  VALUES(v_version,(v_e->>'from_stage_id')::uuid,(v_e->>'to_stage_id')::uuid,
   (v_e->>'require_description')::boolean,(v_e->>'require_participant')::boolean,
   (v_e->>'require_confirmation')::boolean);
  INSERT INTO private.crm_transition_role_grants(version_id,from_stage_id,to_stage_id,role_slug)
   SELECT DISTINCT v_version,(v_e->>'from_stage_id')::uuid,(v_e->>'to_stage_id')::uuid,x.value
   FROM jsonb_array_elements_text(v_e->'allowed_roles') x;
 END LOOP;
 v_new:=private.crm_graph_snapshot(v_version);
 v_revision:=private.e1_admin_record(v_actor,'process.draft.save',v_version::text,v_old,v_new);
 RETURN v_new||jsonb_build_object('configuration_revision',v_revision::text);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_process_draft_save(text,bigint,uuid,uuid,text,jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_process_draft_save(text,bigint,uuid,uuid,text,jsonb) TO service_role;
-- Owner list also exposes the revision when the process catalog is empty,
-- so the first process can be created without guessing a revision.
CREATE FUNCTION public.local_crm_process_editor_list(p_token text,p_limit integer,p_offset integer)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_revision bigint; v_items jsonb; v_next integer;
BEGIN
 SELECT revision INTO v_revision FROM private.e1_admin_state WHERE singleton;
 PERFORM private.e1_admin_guard(p_token,v_revision);
 IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100 OR p_offset IS NULL OR p_offset NOT BETWEEN 0 AND 1000000
 THEN RAISE EXCEPTION 'Invalid process page' USING errcode='22023'; END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('process_id',q.process_id,'version_id',q.version_id,
  'name',q.name,'version_no',q.version_no,'published',q.published,'active',q.active)
  ORDER BY q.name,q.process_id,q.version_no DESC),'[]'::jsonb) INTO v_items
 FROM (
  SELECT p.id AS process_id,v.id AS version_id,p.name,v.version_no,v.published_at IS NOT NULL AS published,p.active
  FROM private.e1_processes p JOIN private.crm_process_versions v ON v.process_id=p.id
  ORDER BY p.name,p.id,v.version_no DESC LIMIT p_limit+1 OFFSET p_offset
 ) q;
 IF jsonb_array_length(v_items)>p_limit THEN
  v_items:=v_items-p_limit; v_next:=p_offset+p_limit;
 END IF;
 RETURN jsonb_build_object('configuration_revision',v_revision::text,'items',v_items,'next_offset',v_next,
 'eligible_roles',coalesce((SELECT jsonb_agg(jsonb_build_object('slug',r.slug,'name',r.name) ORDER BY r.name,r.slug)
 FROM public.app_roles r WHERE r.active AND NOT r.is_system),'[]'::jsonb));
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_process_editor_list(text,integer,integer) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_process_editor_list(text,integer,integer) TO service_role;


-- Bind the unique existing owner; no grant of business operations.
INSERT INTO private.e1_admin_state(owner_id)
SELECT p.id FROM public.profiles p JOIN public.app_roles r ON r.slug=p.role JOIN public.app_users u ON u.id=p.id
WHERE p.role='superuser' AND p.active AND r.active AND NOT u.locked_permanently AND (u.locked_until IS NULL OR u.locked_until<=now());
DO $verify$
BEGIN
 IF (SELECT count(*) FROM private.e1_admin_state)<>1 OR (SELECT count(*) FROM public.app_permissions)<>84
 OR EXISTS(SELECT 1 FROM private.e1_role_permissions)
 OR EXISTS(SELECT 1 FROM public.app_role_permissions)
 OR EXISTS(SELECT 1 FROM private.crm_requests)
 OR EXISTS(SELECT 1 FROM private.e1_processes)
 THEN RAISE EXCEPTION 'Unexpected seed state'; END IF;
 IF EXISTS(SELECT 1 FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
 WHERE n.nspname='private' AND c.relkind='r' AND (c.relname LIKE 'e1\_%' ESCAPE '\' OR c.relname LIKE 'crm\_%' ESCAPE '\')
 AND (NOT c.relrowsecurity OR has_table_privilege('anon',c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
 OR has_table_privilege('authenticated',c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
 OR has_table_privilege('service_role',c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')))
 THEN RAISE EXCEPTION 'New table privilege/RLS check failed'; END IF;
 IF EXISTS(SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
 WHERE n.nspname='public' AND (p.proname LIKE 'local_crm\_%' ESCAPE '\' OR p.proname='local_e1_task_summary')
 AND (has_function_privilege('anon',p.oid,'EXECUTE') OR has_function_privilege('authenticated',p.oid,'EXECUTE')
 OR NOT has_function_privilege('service_role',p.oid,'EXECUTE')))
 THEN RAISE EXCEPTION 'New public RPC privilege check failed'; END IF;
 IF to_regprocedure('public.local_crm_request_transition(text,uuid,bigint,uuid)') IS NOT NULL
 THEN RAISE EXCEPTION 'Broad transition RPC remains'; END IF;
END $verify$;

COMMIT;