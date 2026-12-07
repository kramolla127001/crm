-- Run after board projection fixtures in disposable CI only.
\ir workflow-wip.candidate.sql
\ir workflow-wip-integration.candidate.sql

DO $test$
DECLARE rev bigint; staff uuid; role_id text; v jsonb; pr uuid; ver uuid;
 s uuid:=gen_random_uuid(); a uuid:=gen_random_uuid(); b uuid:=gen_random_uuid(); e uuid:=gen_random_uuid();
 v_initial_rule uuid; second_rule uuid; q uuid; q2 uuid; q3 uuid; k1 uuid:=gen_random_uuid(); k2 uuid:=gen_random_uuid(); k3 uuid:=gen_random_uuid();
 board uuid; c1 uuid:=gen_random_uuid(); c2 uuid:=gen_random_uuid(); c3 uuid:=gen_random_uuid(); c4 uuid:=gen_random_uuid();
 baseline bigint; before_audit bigint;
BEGIN
 SELECT revision INTO STRICT rev FROM private.e1_admin_state WHERE singleton;
 staff:=private.local_actor('published-access-staff');
 SELECT role INTO STRICT role_id FROM public.profiles WHERE id=staff;
 v:=public.local_crm_process_draft_save('fixture-token-3',rev,null,null,'WIP integration fixture process',
 jsonb_build_object('stages',jsonb_build_array(
 jsonb_build_object('id',s,'name','Start','is_initial',true,'is_terminal',false),
 jsonb_build_object('id',a,'name','Working','is_initial',false,'is_terminal',false),
 jsonb_build_object('id',b,'name','Review','is_initial',false,'is_terminal',false),
 jsonb_build_object('id',e,'name','Done','is_initial',false,'is_terminal',true)),
 'transitions',jsonb_build_array(
 jsonb_build_object('from_stage_id',s,'to_stage_id',a,'require_description',false,'require_participant',false,'require_confirmation',false,'allowed_roles',jsonb_build_array(role_id)),
 jsonb_build_object('from_stage_id',a,'to_stage_id',b,'require_description',false,'require_participant',false,'require_confirmation',false,'allowed_roles',jsonb_build_array(role_id)),
 jsonb_build_object('from_stage_id',b,'to_stage_id',e,'require_description',false,'require_participant',false,'require_confirmation',false,'allowed_roles',jsonb_build_array(role_id)))));
 pr:=(v->>'process_id')::uuid;ver:=(v->>'version_id')::uuid;rev:=rev+1;
 PERFORM public.local_crm_publish_process('fixture-token-3',rev,ver);rev:=rev+1;
 -- Existing explicit fixture grants: tasks.create/requests.transition/tasks.view_details, scope created.
 SET LOCAL ROLE service_role;
 BEGIN
 PERFORM public.local_crm_wip_rule_save('published-access-staff',rev,NULL,pr,'Forbidden','global',NULL,NULL,1,true,ARRAY[s]);RAISE EXCEPTION 'Nonowner WIP configuration';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN
 PERFORM public.local_crm_wip_rule_save('fixture-token-3',rev-1,NULL,pr,'Stale','global',NULL,NULL,1,true,ARRAY[s]);RAISE EXCEPTION 'Stale WIP configuration';
 EXCEPTION WHEN serialization_failure THEN NULL; END;
 BEGIN
 PERFORM public.local_crm_wip_rule_save('fixture-token-3',rev,NULL,pr,'Terminal','global',NULL,NULL,1,true,ARRAY[e]);RAISE EXCEPTION 'Terminal WIP configuration';
 EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 v:=public.local_crm_wip_rule_save('fixture-token-3',rev,NULL,pr,'Initial capacity','global',NULL,NULL,1,true,ARRAY[s]);v_initial_rule:=(v->>'id')::uuid;rev:=rev+1;
 v:=public.local_crm_wip_rule_save('fixture-token-3',rev,NULL,pr,'Working capacity','global',NULL,NULL,1,true,ARRAY[a,b]);second_rule:=(v->>'id')::uuid;rev:=rev+1;
 v:=public.local_crm_board_save('fixture-token-3',rev,NULL,'WIP integration board',true,
 jsonb_build_array(jsonb_build_object('id',c1,'name','Start','stage_ids',jsonb_build_array(s)),jsonb_build_object('id',c2,'name','Working','stage_ids',jsonb_build_array(a)),jsonb_build_object('id',c3,'name','Review','stage_ids',jsonb_build_array(b)),jsonb_build_object('id',c4,'name','Done','stage_ids',jsonb_build_array(e))),ARRAY[role_id]);
 board:=(v->>'id')::uuid;rev:=rev+1;
 q:=(public.local_crm_request_create_once('published-access-staff',k1,pr,NULL,NULL,'WIP first','')->>'id')::uuid;
 IF public.local_crm_request_create_once('published-access-staff',k1,pr,NULL,NULL,'WIP first','')->>'replayed' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Full replay failed'; END IF;
 BEGIN
 PERFORM public.local_crm_request_create_once('published-access-staff',k2,pr,NULL,NULL,'WIP second','');RAISE EXCEPTION 'Initial limit bypass';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'Capacity limit reached' THEN RAISE; END IF; END;
 BEGIN
 PERFORM public.local_crm_request_create_once_override('published-access-staff',k2,pr,NULL,NULL,'WIP second','','Urgent');RAISE EXCEPTION 'Unauthorized override';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 RESET ROLE;
 IF EXISTS(SELECT 1 FROM private.crm_request_creation_keys WHERE operation_id=k2)
 OR EXISTS(SELECT 1 FROM private.crm_requests WHERE process_id=pr AND title='WIP second') THEN RAISE EXCEPTION 'Rejected create not atomic'; END IF;
 SET LOCAL ROLE service_role;
 PERFORM public.local_crm_role_grant_set('fixture-token-3',rev,role_id,'requests.wip_override',ARRAY['created'],ARRAY[]::uuid[]);rev:=rev+1;
 BEGIN
 PERFORM public.local_crm_request_create_once_override('published-access-staff',k2,pr,NULL,NULL,'WIP second','',chr(9)||chr(10));RAISE EXCEPTION 'Empty override reason';
 EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 q2:=(public.local_crm_request_create_once_override('published-access-staff',k2,pr,NULL,NULL,'WIP second','','Approved urgent intake')->>'id')::uuid;
 IF public.local_crm_request_create_once_override('published-access-staff',k2,pr,NULL,NULL,'WIP second','','Approved urgent intake')->>'replayed' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Override replay failed'; END IF;
 BEGIN
 PERFORM public.local_crm_request_create_once_override('published-access-staff',k2,pr,NULL,NULL,'WIP second','','Different reason');RAISE EXCEPTION 'Override receipt payload mismatch';
 EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 -- Explicit permission does not silently bypass a normal operation.
 BEGIN
 PERFORM public.local_crm_request_create_once('published-access-staff',k3,pr,NULL,NULL,'WIP third','');RAISE EXCEPTION 'Implicit override';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'Capacity limit reached' THEN RAISE; END IF; END;
 PERFORM public.local_crm_request_transition_checked('published-access-staff',q,0,a,false);
 BEGIN
 PERFORM public.local_crm_board_move('published-access-staff',board,q2,c1,c2,0,a,false);RAISE EXCEPTION 'Board move bypass';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'Capacity limit reached' THEN RAISE; END IF; END;
 BEGIN
 PERFORM public.local_crm_request_transition_checked('published-access-staff',q2,0,a,false);RAISE EXCEPTION 'Direct move bypass';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'Capacity limit reached' THEN RAISE; END IF; END;
 RESET ROLE;
 IF (SELECT revision FROM private.crm_requests WHERE id=q2)<>0 OR (SELECT count(*) FROM private.crm_request_events WHERE request_id=q2)<>1 THEN RAISE EXCEPTION 'Failed transition mutated request'; END IF;
 SET LOCAL ROLE service_role;
 PERFORM public.local_crm_board_move_override('published-access-staff',board,q2,c1,c2,0,a,false,'Approved urgent work');
 -- Group already over capacity; same-bucket move and exit must still work.
 PERFORM public.local_crm_request_transition_checked('published-access-staff',q,1,b,false);
 PERFORM public.local_crm_request_transition_checked('published-access-staff',q,2,e,false);
 q3:=(public.local_crm_request_create_once('published-access-staff',k3,pr,NULL,NULL,'WIP third','')->>'id')::uuid;
 PERFORM public.local_crm_role_grant_set('fixture-token-3',rev,role_id,'requests.wip_override',ARRAY[]::text[],ARRAY[]::uuid[]);rev:=rev+1;
 BEGIN
 PERFORM public.local_crm_request_transition_checked_override('published-access-staff',q3,0,a,false,'Revoked override');RAISE EXCEPTION 'Revoked override accepted';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 RESET ROLE;
 IF (SELECT count(*) FROM private.crm_wip_override_audit x WHERE x.rule_id IN(v_initial_rule,second_rule))<>2
 OR NOT EXISTS(SELECT 1 FROM private.crm_wip_override_audit x WHERE x.request_id=q2 AND x.request_revision=0 AND x.rule_id=v_initial_rule AND x.actor_id=staff AND x.reason='Approved urgent intake')
 OR NOT EXISTS(SELECT 1 FROM private.crm_wip_override_audit x WHERE x.request_id=q2 AND x.request_revision=1 AND x.rule_id=second_rule AND x.actor_id=staff AND x.reason='Approved urgent work')
 THEN RAISE EXCEPTION 'Override audit mismatch'; END IF;
 IF (SELECT stage_id FROM private.crm_requests WHERE id=q) IS DISTINCT FROM e OR (SELECT revision FROM private.crm_requests WHERE id=q3)<>0 THEN RAISE EXCEPTION 'Final state mismatch'; END IF;
 IF EXISTS(SELECT 1 FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='private' AND c.relname IN ('crm_wip_rules','crm_wip_rule_stages','crm_wip_override_audit') AND (NOT c.relrowsecurity OR has_table_privilege('anon',c.oid,'SELECT,INSERT,UPDATE,DELETE') OR has_table_privilege('authenticated',c.oid,'SELECT,INSERT,UPDATE,DELETE') OR has_table_privilege('service_role',c.oid,'SELECT,INSERT,UPDATE,DELETE'))) THEN RAISE EXCEPTION 'WIP table ACL'; END IF;
 IF EXISTS(SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public' AND p.proname IN ('local_crm_wip_rule_save','local_crm_request_create_once_override','local_crm_request_transition_checked_override','local_crm_board_move_override') AND (has_function_privilege('anon',p.oid,'EXECUTE') OR has_function_privilege('authenticated',p.oid,'EXECUTE') OR NOT has_function_privilege('service_role',p.oid,'EXECUTE'))) THEN RAISE EXCEPTION 'WIP public RPC ACL'; END IF;
END $test$;
SELECT 'WIP canonical create transition override assertions passed' AS result;

-- Leave a dedicated empty capacity-one process for the two-connection CI test.
DO $race$
DECLARE rev bigint; v jsonb; pr uuid; ver uuid; role_id text; s uuid:=gen_random_uuid(); e uuid:=gen_random_uuid();
BEGIN
 SELECT revision INTO STRICT rev FROM private.e1_admin_state WHERE singleton;
 SELECT role INTO STRICT role_id FROM public.profiles WHERE id=private.local_actor('published-access-staff');
 v:=public.local_crm_process_draft_save('fixture-token-3',rev,NULL,NULL,'WIP concurrency fixture process',
 jsonb_build_object('stages',jsonb_build_array(
 jsonb_build_object('id',s,'name','Start','is_initial',true,'is_terminal',false),
 jsonb_build_object('id',e,'name','Done','is_initial',false,'is_terminal',true)),
 'transitions',jsonb_build_array(jsonb_build_object('from_stage_id',s,'to_stage_id',e,'require_description',false,'require_participant',false,'require_confirmation',false,'allowed_roles',jsonb_build_array(role_id)))));
 pr:=(v->>'process_id')::uuid;ver:=(v->>'version_id')::uuid;rev:=rev+1;
 PERFORM public.local_crm_publish_process('fixture-token-3',rev,ver);rev:=rev+1;
 PERFORM public.local_crm_wip_rule_save('fixture-token-3',rev,NULL,pr,'Race capacity','global',NULL,NULL,1,true,ARRAY[s]);
END $race$;

-- Fixed department/team buckets overlap without constraining unrelated units.
DO $scopes$
DECLARE rev bigint; staff uuid; role_id text; v jsonb; pr uuid; ver uuid;
 s uuid:=gen_random_uuid(); e uuid:=gen_random_uuid(); dep_a uuid; dep_b uuid; team_a1 uuid; team_a2 uuid; team_b uuid;
 denied_key uuid:=gen_random_uuid();
BEGIN
 SELECT revision INTO STRICT rev FROM private.e1_admin_state WHERE singleton;
 staff:=private.local_actor('published-access-staff');
 SELECT role INTO STRICT role_id FROM public.profiles WHERE id=staff;
 v:=public.local_crm_org_unit_save('fixture-token-3',rev,'department',NULL,NULL,'WIP scope department A');dep_a:=(v->>'id')::uuid;rev:=rev+1;
 v:=public.local_crm_org_unit_save('fixture-token-3',rev,'department',NULL,NULL,'WIP scope department B');dep_b:=(v->>'id')::uuid;rev:=rev+1;
 v:=public.local_crm_org_unit_save('fixture-token-3',rev,'team',NULL,dep_a,'WIP scope team A1');team_a1:=(v->>'id')::uuid;rev:=rev+1;
 v:=public.local_crm_org_unit_save('fixture-token-3',rev,'team',NULL,dep_a,'WIP scope team A2');team_a2:=(v->>'id')::uuid;rev:=rev+1;
 v:=public.local_crm_org_unit_save('fixture-token-3',rev,'team',NULL,dep_b,'WIP scope team B');team_b:=(v->>'id')::uuid;rev:=rev+1;
 v:=public.local_crm_process_draft_save('fixture-token-3',rev,NULL,NULL,'WIP scoped fixture process',
 jsonb_build_object('stages',jsonb_build_array(
 jsonb_build_object('id',s,'name','Start','is_initial',true,'is_terminal',false),
 jsonb_build_object('id',e,'name','Done','is_initial',false,'is_terminal',true)),
 'transitions',jsonb_build_array(jsonb_build_object('from_stage_id',s,'to_stage_id',e,'require_description',false,'require_participant',false,'require_confirmation',false,'allowed_roles',jsonb_build_array(role_id)))));
 pr:=(v->>'process_id')::uuid;ver:=(v->>'version_id')::uuid;rev:=rev+1;
 PERFORM public.local_crm_publish_process('fixture-token-3',rev,ver);rev:=rev+1;
 PERFORM public.local_crm_role_grant_set('fixture-token-3',rev,role_id,'tasks.create',ARRAY['all'],ARRAY[]::uuid[]);rev:=rev+1;
 PERFORM public.local_crm_wip_rule_save('fixture-token-3',rev,NULL,pr,'Department A capacity','department',dep_a,NULL,2,true,ARRAY[s]);rev:=rev+1;
 PERFORM public.local_crm_wip_rule_save('fixture-token-3',rev,NULL,pr,'Team A1 capacity','team',NULL,team_a1,1,true,ARRAY[s]);rev:=rev+1;
 SET LOCAL ROLE service_role;
 PERFORM public.local_crm_request_create_once('published-access-staff',gen_random_uuid(),pr,dep_a,team_a1,'A1 first','');
 BEGIN
 PERFORM public.local_crm_request_create_once('published-access-staff',denied_key,pr,dep_a,team_a1,'A1 denied','');RAISE EXCEPTION 'Team capacity bypass';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'Capacity limit reached' THEN RAISE; END IF; END;
 PERFORM public.local_crm_request_create_once('published-access-staff',gen_random_uuid(),pr,dep_a,team_a2,'A2 first','');
 BEGIN
 PERFORM public.local_crm_request_create_once('published-access-staff',denied_key,pr,dep_a,team_a2,'A2 denied','');RAISE EXCEPTION 'Department capacity bypass';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'Capacity limit reached' THEN RAISE; END IF; END;
 PERFORM public.local_crm_request_create_once('published-access-staff',gen_random_uuid(),pr,dep_b,team_b,'B first','');
 PERFORM public.local_crm_request_create_once('published-access-staff',gen_random_uuid(),pr,NULL,NULL,'Unassigned first','');
 PERFORM public.local_crm_role_grant_set('fixture-token-3',rev,role_id,'tasks.create',ARRAY['created'],ARRAY[]::uuid[]);
 RESET ROLE;
 IF (SELECT count(*) FROM private.crm_requests WHERE process_id=pr)<>4 OR EXISTS(SELECT 1 FROM private.crm_request_creation_keys WHERE operation_id=denied_key)
 THEN RAISE EXCEPTION 'Scoped capacity atomicity'; END IF;
END $scopes$;
SELECT 'WIP department and team scope assertions passed' AS result;
