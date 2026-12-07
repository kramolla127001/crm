\set ON_ERROR_STOP on
-- Run ONLY against a fresh disposable PostgreSQL database named crm_e1_isolated_test.
-- Minimal structural fixture, not a full Supabase or migration replay.
DO $guard$ BEGIN
 IF current_database() <> 'crm_e1_isolated_test'
    OR to_regclass('public.app_roles') IS NOT NULL
    OR to_regnamespace('private') IS NOT NULL THEN
   RAISE EXCEPTION 'Refusing to run outside a fresh dedicated test database';
 END IF;
END $guard$;

CREATE ROLE anon NOLOGIN;
CREATE ROLE authenticated NOLOGIN;
CREATE ROLE service_role NOLOGIN BYPASSRLS;
CREATE SCHEMA private;
CREATE SCHEMA extensions;
CREATE EXTENSION pgcrypto WITH SCHEMA extensions;
GRANT USAGE ON SCHEMA private TO authenticated;

CREATE TABLE public.app_roles (
 slug text PRIMARY KEY, name text NOT NULL, active boolean NOT NULL DEFAULT true
);
CREATE TABLE public.app_permissions (
 key text PRIMARY KEY,label text NOT NULL,group_name text NOT NULL
);
CREATE TABLE public.app_role_permissions (
 role_slug text REFERENCES public.app_roles(slug) ON DELETE CASCADE,
 permission_key text REFERENCES public.app_permissions(key) ON DELETE RESTRICT,
 PRIMARY KEY (role_slug,permission_key)
);
CREATE TABLE public.app_users (
 id uuid PRIMARY KEY,locked_permanently boolean NOT NULL DEFAULT false,locked_until timestamptz
);
CREATE TABLE public.profiles (
 id uuid PRIMARY KEY REFERENCES public.app_users(id) ON DELETE CASCADE,
 role text NOT NULL REFERENCES public.app_roles(slug),active boolean NOT NULL DEFAULT true
);
CREATE TABLE private.app_sessions (
 token_digest text PRIMARY KEY,user_id uuid NOT NULL REFERENCES public.app_users(id) ON DELETE CASCADE,
 expires_at timestamptz NOT NULL,revoked_at timestamptz
);
CREATE TABLE public.tasks (
 id uuid PRIMARY KEY,created_by uuid NOT NULL REFERENCES public.profiles(id),
 manager_id uuid REFERENCES public.profiles(id),
 secondary_manager_id uuid REFERENCES public.profiles(id),
 creator_id uuid REFERENCES public.profiles(id),
 stylist_id uuid REFERENCES public.profiles(id),
 designer_id uuid REFERENCES public.profiles(id)
);
ALTER TABLE public.app_roles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.app_permissions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.app_role_permissions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.app_users ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.app_sessions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.tasks ENABLE ROW LEVEL SECURITY;

-- Exact session resolver retrieved from Preview on 2026-12-07; test schema only.
CREATE OR REPLACE FUNCTION private.local_actor(p_token text)
 RETURNS uuid
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 SELECT s.user_id FROM private.app_sessions s
 JOIN public.app_users u ON u.id=s.user_id
 JOIN public.profiles p ON p.id=u.id
 JOIN public.app_roles r ON r.slug=p.role
 WHERE s.token_digest=encode(extensions.digest(p_token,'sha256'),'hex')
   AND s.revoked_at IS NULL AND s.expires_at>now() AND p.active AND r.active
   AND NOT u.locked_permanently
   AND (u.locked_until IS NULL OR u.locked_until<=now())
 LIMIT 1
$function$;
REVOKE ALL ON FUNCTION private.local_actor(text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION private.local_actor(text) TO service_role;

\ir permission-core.candidate.sql

DO $test$
BEGIN
 IF (SELECT count(*) FROM public.app_permissions) <> 84 THEN RAISE EXCEPTION 'catalog count'; END IF;
 IF EXISTS (SELECT 1 FROM public.app_role_permissions) OR EXISTS (SELECT 1 FROM private.e1_role_permissions) THEN RAISE EXCEPTION 'unexpected role grant'; END IF;
 IF EXISTS (SELECT 1 FROM private.e1_task_permission_scopes) THEN RAISE EXCEPTION 'unexpected scope grant'; END IF;
END $test$;

INSERT INTO public.app_roles(slug,name,active) VALUES
 ('custom_a','Custom A',true),('custom_b','Custom B',true),
 ('superuser','Owner',true),('inactive_role','Disabled role',false),
 ('no_scope','No resource scope',true);
INSERT INTO public.app_users(id)
SELECT ('00000000-0000-4000-8000-'||lpad(i::text,12,'0'))::uuid
FROM generate_series(1,8) i;
INSERT INTO public.profiles(id,role,active)
SELECT ('00000000-0000-4000-8000-'||lpad(i::text,12,'0'))::uuid, role, active
FROM (VALUES(1,'custom_a',true),(2,'custom_b',true),(3,'superuser',true),
 (4,'inactive_role',true),(5,'custom_a',false),(6,'no_scope',true),
 (7,'custom_a',true),(8,'custom_a',true)) v(i,role,active);
INSERT INTO private.app_sessions(token_digest,user_id,expires_at)
SELECT encode(extensions.digest('fixture-token-'||i,'sha256'),'hex'),
 ('00000000-0000-4000-8000-'||lpad(i::text,12,'0'))::uuid,now()+interval '1 hour'
FROM generate_series(1,8) i;
UPDATE private.app_sessions SET revoked_at=now() WHERE user_id='00000000-0000-4000-8000-000000000007';
UPDATE public.app_users SET locked_permanently=true WHERE id='00000000-0000-4000-8000-000000000008';
INSERT INTO private.app_sessions(token_digest,user_id,expires_at) VALUES
 (encode(extensions.digest('expired-fixture','sha256'),'hex'),'00000000-0000-4000-8000-000000000001',now()-interval '1 hour');

INSERT INTO private.e1_role_permissions(role_slug,permission_key)
SELECT slug,'tasks.edit_article' FROM public.app_roles WHERE slug<>'superuser';
INSERT INTO private.e1_role_permissions(role_slug,permission_key)
VALUES ('custom_a','tasks.view_details'),('custom_b','tasks.view_details');
INSERT INTO private.e1_task_permission_scopes(role_slug,permission_key,scope)
VALUES ('custom_a','tasks.edit_article','created'),('custom_b','tasks.edit_article','created'),
 ('custom_a','tasks.view_details','assigned'),('custom_b','tasks.view_details','assigned');
INSERT INTO public.tasks(id,created_by,manager_id,creator_id)
VALUES
 ('10000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000002',null),
 ('10000000-0000-4000-8000-000000000002','00000000-0000-4000-8000-000000000002',null,'00000000-0000-4000-8000-000000000001');

-- The assertions count every case and fail on NULL as well as a wrong boolean.
CREATE TEMP TABLE e1_results(name text PRIMARY KEY,actual boolean,expected boolean NOT NULL);
INSERT INTO e1_results VALUES
 ('same grant role A',private.e1_has_explicit_permission('fixture-token-1','tasks.edit_article'),true),
 ('same grant role B',private.e1_has_explicit_permission('fixture-token-2','tasks.edit_article'),true),
 ('no implicit owner grant',private.e1_has_explicit_permission('fixture-token-3','tasks.edit_article'),false),
 ('disabled role',private.e1_has_explicit_permission('fixture-token-4','tasks.edit_article'),false),
 ('disabled profile',private.e1_has_explicit_permission('fixture-token-5','tasks.edit_article'),false),
 ('revoked session',private.e1_has_explicit_permission('fixture-token-7','tasks.edit_article'),false),
 ('locked account',private.e1_has_explicit_permission('fixture-token-8','tasks.edit_article'),false),
 ('expired session',private.e1_has_explicit_permission('expired-fixture','tasks.edit_article'),false),
 ('invalid session',private.e1_has_explicit_permission('invalid','tasks.edit_article'),false),
 ('null session',private.e1_has_explicit_permission(NULL,'tasks.edit_article'),false),
 ('missing grant',private.e1_has_explicit_permission('fixture-token-1','tasks.delete'),false),
 ('unknown key',private.e1_has_explicit_permission('fixture-token-1','unregistered.action'),false),
 ('null key',private.e1_has_explicit_permission('fixture-token-1',NULL),false),
 ('wildcard key',private.e1_has_explicit_permission('fixture-token-1','tasks.*'),false),
 ('created scope matches A',private.e1_has_task_permission('fixture-token-1','tasks.edit_article','10000000-0000-4000-8000-000000000001'),true),
 ('created scope matches B',private.e1_has_task_permission('fixture-token-2','tasks.edit_article','10000000-0000-4000-8000-000000000002'),true),
 ('created scope excludes mere assignment',private.e1_has_task_permission('fixture-token-2','tasks.edit_article','10000000-0000-4000-8000-000000000001'),false),
 ('assigned scope matches manager',private.e1_has_task_permission('fixture-token-2','tasks.view_details','10000000-0000-4000-8000-000000000001'),true),
 ('assigned scope matches creator',private.e1_has_task_permission('fixture-token-1','tasks.view_details','10000000-0000-4000-8000-000000000002'),true),
 ('assigned scope excludes mere initiator',private.e1_has_task_permission('fixture-token-1','tasks.view_details','10000000-0000-4000-8000-000000000001'),false),
 ('explicit grant without scope exists',private.e1_has_explicit_permission('fixture-token-6','tasks.edit_article'),true),
 ('no scope means no task access',private.e1_has_task_permission('fixture-token-6','tasks.edit_article','10000000-0000-4000-8000-000000000001'),false),
 ('missing task',private.e1_has_task_permission('fixture-token-1','tasks.edit_article','10000000-0000-4000-8000-000000000099'),false),
 ('null task',private.e1_has_task_permission('fixture-token-1','tasks.edit_article',NULL),false),
 ('anon function ACL',has_function_privilege('anon','private.e1_has_explicit_permission(text,text)','EXECUTE'),false),
 ('authenticated function ACL',has_function_privilege('authenticated','private.e1_has_task_permission(text,text,uuid)','EXECUTE'),false),
 ('service direct function ACL',has_function_privilege('service_role','private.e1_has_task_permission(text,text,uuid)','EXECUTE'),false),
 ('authenticated table ACL',has_table_privilege('authenticated','private.e1_task_permission_scopes','SELECT,INSERT,UPDATE,DELETE'),false),
 ('service direct table ACL',has_table_privilege('service_role','private.e1_task_permission_scopes','SELECT,INSERT,UPDATE,DELETE'),false),
 ('RLS enabled',(SELECT relrowsecurity FROM pg_class WHERE oid='private.e1_task_permission_scopes'::regclass),true);

INSERT INTO private.e1_task_permission_scopes VALUES ('custom_a','tasks.edit_article','all');
INSERT INTO e1_results VALUES
 ('all requires explicit scope',private.e1_has_task_permission('fixture-token-1','tasks.edit_article','10000000-0000-4000-8000-000000000002'),true),
 ('all does not bypass locked account',private.e1_has_task_permission('fixture-token-8','tasks.edit_article','10000000-0000-4000-8000-000000000002'),false),
 ('all does not imply other operations',private.e1_has_task_permission('fixture-token-1','tasks.delete','10000000-0000-4000-8000-000000000002'),false);
DELETE FROM private.e1_role_permissions WHERE role_slug='custom_a' AND permission_key='tasks.edit_article';
INSERT INTO e1_results VALUES
 ('grant revocation effective',private.e1_has_explicit_permission('fixture-token-1','tasks.edit_article'),false),
 ('scope revocation effective',private.e1_has_task_permission('fixture-token-1','tasks.edit_article','10000000-0000-4000-8000-000000000001'),false),
 ('dependent scopes removed',NOT EXISTS(SELECT 1 FROM private.e1_task_permission_scopes WHERE role_slug='custom_a' AND permission_key='tasks.edit_article'),true),
 ('other role unaffected',private.e1_has_task_permission('fixture-token-2','tasks.edit_article','10000000-0000-4000-8000-000000000002'),true);
DO $test$
DECLARE failed text;
BEGIN
 SELECT string_agg(name,', ' ORDER BY name) INTO failed FROM e1_results WHERE actual IS DISTINCT FROM expected;
 IF failed IS NOT NULL THEN RAISE EXCEPTION 'E1 authorization checks failed: %',failed; END IF;
END $test$;
SELECT count(*) AS passed_checks FROM e1_results;

-- Run extended scopes in the same disposable database after base assertions.
\ir permission-scopes-extended.spec.sql

-- Run protected administration assertions after the extended scope fixture.
\ir permission-admin.spec.sql

-- Verify separation from legacy grants and the first service-only scoped RPC.
\ir task-summary.spec.sql

-- Exercise the clean target request model (no legacy data migration).
\ir clean-requests.spec.sql

-- Exercise publication and the new request lifecycle.
\ir workflow-lifecycle.spec.sql

-- Enforce individual transition rules and retire the broad transition RPC.
\ir workflow-transition-rules.spec.sql

-- Verify audited draft rule configuration.
\ir workflow-rule-editor.spec.sql

-- Exercise the full draft snapshot editor.
\ir workflow-draft-editor.spec.sql

-- Verify canonical role administration.
\ir role-admin-api.spec.sql

-- Verify organizational administration.
\ir org-admin.spec.sql

-- Verify canonical workspace and employee lifecycle.
\ir request-workspace.spec.sql

-- Verify canonical participant assignment and scoped history.
\ir request-participants-history.spec.sql

-- Idempotent creation retires the unkeyed RPC; run last.
\ir request-create-once.spec.sql

-- Published workflow grants are mutable, graph conditions are not.
\ir published-transition-access.spec.sql

-- Verify onboarding state separately from real authentication.
\ir employee-onboarding.spec.sql

-- E3: canonical board configuration and card projection.
\ir ../e3/boards-core.spec.sql
\ir ../e3/board-move.spec.sql
\ir ../e3/board-search.spec.sql
\ir ../e3/board-views.spec.sql
\ir ../e3/board-team.spec.sql

-- Preliminary WIP geometry, without any enforcement or configuration.
\ir ../e3/board-wip-projection.spec.sql

-- WIP authoritative workflow rules and explicit audited override integration.
\ir ../e3/workflow-wip.spec.sql

-- WIP presentation thresholds never grant access or constrain the workflow.
\ir ../e3/board-wip-warning.spec.sql

-- Employee WIP and atomic stage handoff; no real user data.
\ir ../e3/stage-responsibility.spec.sql

-- Separate request-scoped audit permission and restricted read projection.
\ir ../e3/wip-audit.spec.sql
