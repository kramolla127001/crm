-- Loaded by permission-core.spec.sql after its 37 base checks.
-- Existing fixtures and disposable database guard are required.
\ir permission-scopes-extended.candidate.sql

INSERT INTO private.e1_departments(id,name) VALUES
 ('20000000-0000-4000-8000-000000000001','Department A'),
 ('20000000-0000-4000-8000-000000000002','Department B');
INSERT INTO private.e1_teams(id,department_id,name) VALUES
 ('30000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001','Team A'),
 ('30000000-0000-4000-8000-000000000002','20000000-0000-4000-8000-000000000002','Team B');
INSERT INTO private.e1_team_members(team_id,user_id) VALUES
 ('30000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000001'),
 ('30000000-0000-4000-8000-000000000002','00000000-0000-4000-8000-000000000002');
INSERT INTO private.e1_department_members(department_id,user_id) VALUES
 ('20000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000002');
INSERT INTO private.e1_processes(id,name) VALUES
 ('40000000-0000-4000-8000-000000000001','Process A'),
 ('40000000-0000-4000-8000-000000000002','Process B');
INSERT INTO private.e1_task_context(task_id,department_id,team_id,process_id) VALUES
 ('10000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001','40000000-0000-4000-8000-000000000001'),
 ('10000000-0000-4000-8000-000000000002','20000000-0000-4000-8000-000000000002','30000000-0000-4000-8000-000000000002','40000000-0000-4000-8000-000000000002');
INSERT INTO public.tasks(id,created_by) VALUES
 ('10000000-0000-4000-8000-000000000003','00000000-0000-4000-8000-000000000001');
-- Each operation has its own scope; no unrelated permission inherits it.
INSERT INTO private.e1_role_permissions(role_slug,permission_key)
SELECT role_slug,permission_key FROM
 (VALUES ('custom_a'),('custom_b')) r(role_slug)
 CROSS JOIN (VALUES ('tasks.edit_priority'),('tasks.edit_description'),('tasks.edit_product_url')) p(permission_key);
INSERT INTO private.e1_task_permission_scopes VALUES
 ('custom_a','tasks.edit_priority','team'),('custom_b','tasks.edit_priority','team'),
 ('custom_a','tasks.edit_description','department'),('custom_b','tasks.edit_description','department'),
 ('custom_a','tasks.edit_product_url','process'),('custom_b','tasks.edit_product_url','process');
INSERT INTO private.e1_task_permission_processes(role_slug,permission_key,process_id) VALUES
 ('custom_a','tasks.edit_product_url','40000000-0000-4000-8000-000000000002');

CREATE TEMP TABLE e1_extended_results(name text PRIMARY KEY,actual boolean,expected boolean NOT NULL);
INSERT INTO e1_extended_results VALUES
 ('team A matches',private.e1_has_task_permission('fixture-token-1','tasks.edit_priority','10000000-0000-4000-8000-000000000001'),true),
 ('team B matches',private.e1_has_task_permission('fixture-token-2','tasks.edit_priority','10000000-0000-4000-8000-000000000002'),true),
 ('team A excludes B',private.e1_has_task_permission('fixture-token-1','tasks.edit_priority','10000000-0000-4000-8000-000000000002'),false),
 ('team B excludes A',private.e1_has_task_permission('fixture-token-2','tasks.edit_priority','10000000-0000-4000-8000-000000000001'),false),
 ('team does not imply department membership',private.e1_has_task_permission('fixture-token-1','tasks.edit_description','10000000-0000-4000-8000-000000000001'),false),
 ('department A matches independent of team',private.e1_has_task_permission('fixture-token-2','tasks.edit_description','10000000-0000-4000-8000-000000000001'),true),
 ('department A excludes B',private.e1_has_task_permission('fixture-token-2','tasks.edit_description','10000000-0000-4000-8000-000000000002'),false),
 ('selected process B matches',private.e1_has_task_permission('fixture-token-1','tasks.edit_product_url','10000000-0000-4000-8000-000000000002'),true),
 ('unselected process A denied',private.e1_has_task_permission('fixture-token-1','tasks.edit_product_url','10000000-0000-4000-8000-000000000001'),false),
 ('empty selected process list denies',private.e1_has_task_permission('fixture-token-2','tasks.edit_product_url','10000000-0000-4000-8000-000000000002'),false),
 ('no context denies team',private.e1_has_task_permission('fixture-token-1','tasks.edit_priority','10000000-0000-4000-8000-000000000003'),false),
 ('no context denies department',private.e1_has_task_permission('fixture-token-2','tasks.edit_description','10000000-0000-4000-8000-000000000003'),false),
 ('no context denies process',private.e1_has_task_permission('fixture-token-1','tasks.edit_product_url','10000000-0000-4000-8000-000000000003'),false),
 ('unknown key denied',private.e1_has_task_permission('fixture-token-1','unknown.key','10000000-0000-4000-8000-000000000001'),false),
 ('locked user denied',private.e1_has_task_permission('fixture-token-8','tasks.edit_priority','10000000-0000-4000-8000-000000000001'),false),
 ('legacy assigned scope preserved',private.e1_has_task_permission('fixture-token-2','tasks.view_details','10000000-0000-4000-8000-000000000001'),true),
 ('legacy created scope preserved',private.e1_has_task_permission('fixture-token-2','tasks.edit_article','10000000-0000-4000-8000-000000000002'),true),
 ('all seven new tables protected by RLS',(SELECT count(*)=7 FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='private' AND c.relname IN ('e1_departments','e1_teams','e1_department_members','e1_team_members','e1_processes','e1_task_context','e1_task_permission_processes') AND c.relrowsecurity),true),
 ('all seven new tables deny client and service privileges',NOT EXISTS(SELECT 1 FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='private' AND c.relname IN ('e1_departments','e1_teams','e1_department_members','e1_team_members','e1_processes','e1_task_context','e1_task_permission_processes') AND (has_table_privilege('anon',c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') OR has_table_privilege('authenticated',c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') OR has_table_privilege('service_role',c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER'))),true);
UPDATE private.e1_team_members SET active=false WHERE team_id='30000000-0000-4000-8000-000000000001';
INSERT INTO e1_extended_results VALUES
 ('disabled membership denies',private.e1_has_task_permission('fixture-token-1','tasks.edit_priority','10000000-0000-4000-8000-000000000001'),false);
UPDATE private.e1_team_members SET active=true WHERE team_id='30000000-0000-4000-8000-000000000001';
UPDATE private.e1_teams SET active=false WHERE id='30000000-0000-4000-8000-000000000001';
INSERT INTO e1_extended_results VALUES
 ('disabled team denies',private.e1_has_task_permission('fixture-token-1','tasks.edit_priority','10000000-0000-4000-8000-000000000001'),false);
UPDATE private.e1_teams SET active=true WHERE id='30000000-0000-4000-8000-000000000001';
UPDATE private.e1_departments SET active=false WHERE id='20000000-0000-4000-8000-000000000001';
INSERT INTO e1_extended_results VALUES
 ('disabled department denies own scope',private.e1_has_task_permission('fixture-token-2','tasks.edit_description','10000000-0000-4000-8000-000000000001'),false),
 ('disabled parent department denies team scope',private.e1_has_task_permission('fixture-token-1','tasks.edit_priority','10000000-0000-4000-8000-000000000001'),false);
UPDATE private.e1_departments SET active=true WHERE id='20000000-0000-4000-8000-000000000001';
UPDATE private.e1_processes SET active=false WHERE id='40000000-0000-4000-8000-000000000002';
INSERT INTO e1_extended_results VALUES
 ('disabled process denies',private.e1_has_task_permission('fixture-token-1','tasks.edit_product_url','10000000-0000-4000-8000-000000000002'),false);
UPDATE private.e1_processes SET active=true WHERE id='40000000-0000-4000-8000-000000000002';
DELETE FROM private.e1_task_permission_scopes WHERE role_slug='custom_a' AND permission_key='tasks.edit_product_url' AND scope='process';
INSERT INTO e1_extended_results VALUES
 ('process scope revocation denies',private.e1_has_task_permission('fixture-token-1','tasks.edit_product_url','10000000-0000-4000-8000-000000000002'),false),
 ('process selection cascades',NOT EXISTS(SELECT 1 FROM private.e1_task_permission_processes WHERE role_slug='custom_a' AND permission_key='tasks.edit_product_url'),true);
DO $test$
DECLARE failed text;
BEGIN
 BEGIN
   UPDATE private.e1_task_context SET department_id='20000000-0000-4000-8000-000000000002'
    WHERE task_id='10000000-0000-4000-8000-000000000001';
   RAISE EXCEPTION 'inconsistent team department accepted';
 EXCEPTION WHEN foreign_key_violation THEN NULL;
 END;
 SELECT string_agg(name,', ' ORDER BY name) INTO failed FROM e1_extended_results WHERE actual IS DISTINCT FROM expected;
 IF failed IS NOT NULL THEN RAISE EXCEPTION 'Extended scope checks failed: %',failed; END IF;
END $test$;
SELECT count(*) AS extended_passed_checks FROM e1_extended_results;
