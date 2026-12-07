-- Test only, loaded after the base and extended scope fixtures.
-- A real deployment must never add this fixture column or owner binding.
ALTER TABLE public.app_roles ADD COLUMN is_system boolean NOT NULL DEFAULT false;
UPDATE public.app_roles SET is_system=true WHERE slug='superuser';
INSERT INTO public.app_roles(slug,name,is_system) VALUES('pending','Pending',true),('legacy_role','Legacy',true),('custom_super','Other privileged name',false);
\ir permission-admin.candidate.sql

-- Check denial before owner provisioning.
DO $test$
BEGIN
 BEGIN
  PERFORM private.e1_admin_set_task_grant('fixture-token-3',0,'custom_a','tasks.edit_priority',ARRAY['all'],ARRAY[]::uuid[]);
  RAISE EXCEPTION 'unconfigured owner was allowed';
 EXCEPTION WHEN insufficient_privilege THEN NULL;
 END;
END $test$;
INSERT INTO private.e1_admin_state(owner_id) VALUES('00000000-0000-4000-8000-000000000003');

CREATE TEMP TABLE e1_admin_results(name text PRIMARY KEY,actual boolean,expected boolean NOT NULL);
-- Owner-only grant, duplicate selection normalized, explicit process selected.
SELECT private.e1_admin_set_task_grant('fixture-token-3',0,'custom_a','tasks.edit_priority',
 ARRAY['process','process'],ARRAY['40000000-0000-4000-8000-000000000002','40000000-0000-4000-8000-000000000002']::uuid[]);
INSERT INTO e1_admin_results VALUES
 ('revision increments',(SELECT revision=1 FROM private.e1_admin_state),true),
 ('process grants matching task',private.e1_has_task_permission('fixture-token-1','tasks.edit_priority','10000000-0000-4000-8000-000000000002'),true),
 ('previous team scope removed',private.e1_has_task_permission('fixture-token-1','tasks.edit_priority','10000000-0000-4000-8000-000000000001'),false),
 ('duplicate scopes normalized',(SELECT count(*)=1 FROM private.e1_task_permission_scopes WHERE role_slug='custom_a' AND permission_key='tasks.edit_priority'),true),
 ('duplicate process ids normalized',(SELECT count(*)=1 FROM private.e1_task_permission_processes WHERE role_slug='custom_a' AND permission_key='tasks.edit_priority'),true),
 ('audit retains old and new scopes',(SELECT previous->'scopes'='["team"]'::jsonb AND current_value->'scopes'='["process"]'::jsonb FROM private.e1_admin_audit WHERE revision=1),true);

DO $test$
BEGIN
 BEGIN
  PERFORM private.e1_admin_set_task_grant('fixture-token-1',1,'custom_a','tasks.edit_priority',ARRAY['all'],ARRAY[]::uuid[]);
  RAISE EXCEPTION 'self escalation allowed';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN
  PERFORM private.e1_admin_set_membership('fixture-token-1',1,'team','30000000-0000-4000-8000-000000000002','00000000-0000-4000-8000-000000000001',true);
  RAISE EXCEPTION 'self membership escalation allowed';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN
  PERFORM private.e1_admin_set_task_grant('invalid',1,'custom_a','tasks.edit_priority',ARRAY['all'],ARRAY[]::uuid[]);
  RAISE EXCEPTION 'invalid session allowed';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN
  PERFORM private.e1_admin_set_task_grant('fixture-token-3',0,'custom_a','tasks.edit_priority',ARRAY['all'],ARRAY[]::uuid[]);
  RAISE EXCEPTION 'stale revision allowed';
 EXCEPTION WHEN serialization_failure THEN NULL; END;
 BEGIN
  PERFORM private.e1_admin_set_task_grant('fixture-token-3',1,'superuser','tasks.edit_priority',ARRAY['all'],ARRAY[]::uuid[]);
  RAISE EXCEPTION 'owner role mutation allowed';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN
  PERFORM private.e1_admin_set_task_grant('fixture-token-3',1,'pending','tasks.edit_priority',ARRAY['all'],ARRAY[]::uuid[]);
  RAISE EXCEPTION 'onboarding role mutation allowed';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN
  PERFORM private.e1_admin_set_task_grant('fixture-token-3',1,'legacy_role','tasks.edit_priority',ARRAY['all'],ARRAY[]::uuid[]);
  RAISE EXCEPTION 'legacy system role mutation allowed';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN
  PERFORM private.e1_admin_set_task_grant('fixture-token-3',1,'custom_a','security.unlock_accounts',ARRAY['all'],ARRAY[]::uuid[]);
  RAISE EXCEPTION 'unclassified admin grant allowed';
 EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN
  PERFORM private.e1_admin_set_task_grant('fixture-token-3',1,'custom_a','tasks.edit_priority',ARRAY['process'],ARRAY[]::uuid[]);
  RAISE EXCEPTION 'empty process selector allowed';
 EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN
  PERFORM private.e1_admin_set_task_grant('fixture-token-3',1,'custom_a','tasks.edit_priority',ARRAY['all'],ARRAY['40000000-0000-4000-8000-000000000002']::uuid[]);
  RAISE EXCEPTION 'process ids without scope allowed';
 EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN
  PERFORM private.e1_admin_set_task_grant('fixture-token-3',1,'custom_a','tasks.edit_priority',ARRAY['invalid'],ARRAY[]::uuid[]);
  RAISE EXCEPTION 'unknown scope allowed';
 EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN
  PERFORM private.e1_admin_set_task_grant('fixture-token-3',1,'custom_a','tasks.edit_priority',ARRAY['process'],ARRAY['40000000-0000-4000-8000-000000000099']::uuid[]);
  RAISE EXCEPTION 'unknown process allowed';
 EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
END $test$;
INSERT INTO e1_admin_results VALUES
 ('failed changes do not increment revision',(SELECT revision=1 FROM private.e1_admin_state),true),
 ('failed changes do not write audit',(SELECT count(*)=1 FROM private.e1_admin_audit),true),
 ('failed changes preserve scopes',private.e1_has_task_permission('fixture-token-1','tasks.edit_priority','10000000-0000-4000-8000-000000000002'),true);

-- A second active superuser does not inherit the protected owner identity.
UPDATE public.profiles SET role='superuser' WHERE id='00000000-0000-4000-8000-000000000002';
DO $test$
BEGIN
 BEGIN
  PERFORM private.e1_admin_set_task_grant('fixture-token-2',1,'custom_a','tasks.edit_priority',ARRAY['all'],ARRAY[]::uuid[]);
  RAISE EXCEPTION 'unbound superuser allowed';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $test$;
UPDATE public.profiles SET role='custom_b' WHERE id='00000000-0000-4000-8000-000000000002';

-- Revocation and membership changes take effect on subsequent statements.
SELECT private.e1_admin_set_task_grant('fixture-token-3',1,'custom_a','tasks.edit_priority',ARRAY[]::text[],ARRAY[]::uuid[]);
SELECT private.e1_admin_set_membership('fixture-token-3',2,'team','30000000-0000-4000-8000-000000000002','00000000-0000-4000-8000-000000000001',true);
SELECT private.e1_admin_set_task_grant('fixture-token-3',3,'custom_a','tasks.edit_priority',ARRAY['team'],ARRAY[]::uuid[]);
INSERT INTO e1_admin_results VALUES
 ('new membership and team grant effective',private.e1_has_task_permission('fixture-token-1','tasks.edit_priority','10000000-0000-4000-8000-000000000002'),true),
 ('new membership does not create department membership',NOT EXISTS(SELECT 1 FROM private.e1_department_members WHERE user_id='00000000-0000-4000-8000-000000000001'),true),
 ('revocation audited',(SELECT current_value->'granted'='false'::jsonb FROM private.e1_admin_audit WHERE revision=2),true);
SELECT private.e1_admin_set_membership('fixture-token-3',4,'team','30000000-0000-4000-8000-000000000002','00000000-0000-4000-8000-000000000001',false);
INSERT INTO e1_admin_results VALUES
 ('membership revocation denies',private.e1_has_task_permission('fixture-token-1','tasks.edit_priority','10000000-0000-4000-8000-000000000002'),false),
 ('membership record retained',(SELECT active=false FROM private.e1_team_members WHERE team_id='30000000-0000-4000-8000-000000000002' AND user_id='00000000-0000-4000-8000-000000000001'),true),
 ('audit records actor and sequence',(SELECT count(*)=5 AND bool_and(actor_id='00000000-0000-4000-8000-000000000003') AND min(revision)=1 AND max(revision)=5 FROM private.e1_admin_audit),true),
 ('client cannot mutate grants',has_function_privilege('authenticated','private.e1_admin_set_task_grant(text,bigint,text,text,text[],uuid[])','EXECUTE'),false),
 ('service cannot call internal admin',has_function_privilege('service_role','private.e1_admin_set_membership(text,bigint,text,uuid,uuid,boolean)','EXECUTE'),false),
 ('anon cannot change owner',has_table_privilege('anon','private.e1_admin_state','INSERT,UPDATE,DELETE'),false),
 ('authenticated cannot change audit',has_table_privilege('authenticated','private.e1_admin_audit','INSERT,UPDATE,DELETE'),false),
 ('service cannot change audit',has_table_privilege('service_role','private.e1_admin_audit','INSERT,UPDATE,DELETE'),false),
 ('both admin tables RLS',(SELECT count(*)=2 FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='private' AND c.relname IN ('e1_admin_state','e1_admin_audit') AND c.relrowsecurity),true);
DO $test$
DECLARE failed text;
BEGIN
 SELECT string_agg(name,', ' ORDER BY name) INTO failed FROM e1_admin_results WHERE actual IS DISTINCT FROM expected;
 IF failed IS NOT NULL THEN RAISE EXCEPTION 'Admin tests failed: %',failed; END IF;
END $test$;
SELECT count(*) AS admin_passed_boolean_checks FROM e1_admin_results;
