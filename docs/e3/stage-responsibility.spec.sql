\ir stage-responsibility.candidate.sql
DO $test$
DECLARE rev bigint; staff uuid; worker_a uuid:=gen_random_uuid(); worker_b uuid:=gen_random_uuid(); role_id text; v jsonb; pr uuid; ver uuid;
 s uuid:=gen_random_uuid(); a uuid:=gen_random_uuid(); e uuid:=gen_random_uuid();
 q1 uuid; q2 uuid; q3 uuid; rule_a uuid; rule_b uuid; board uuid; c1 uuid:=gen_random_uuid(); c2 uuid:=gen_random_uuid(); c3 uuid:=gen_random_uuid();
BEGIN
 SELECT revision INTO STRICT rev FROM private.e1_admin_state WHERE singleton;
 staff:=private.local_actor('published-access-staff');
 SELECT role INTO STRICT role_id FROM public.profiles WHERE id=staff;
 INSERT INTO public.app_users(id) VALUES(worker_a),(worker_b);
 INSERT INTO public.profiles(id,role,active) VALUES(worker_a,role_id,true),(worker_b,role_id,true);
 v:=public.local_crm_process_draft_save('fixture-token-3',rev,NULL,NULL,'Stage responsibility fixture process',jsonb_build_object(
 'stages',jsonb_build_array(jsonb_build_object('id',s,'name','Start','is_initial',true,'is_terminal',false),jsonb_build_object('id',a,'name','Work','is_initial',false,'is_terminal',false),jsonb_build_object('id',e,'name','Done','is_initial',false,'is_terminal',true)),
 'transitions',jsonb_build_array(jsonb_build_object('from_stage_id',s,'to_stage_id',a,'require_description',false,'require_participant',false,'require_confirmation',false,'allowed_roles',jsonb_build_array(role_id)),jsonb_build_object('from_stage_id',a,'to_stage_id',e,'require_description',false,'require_participant',false,'require_confirmation',false,'allowed_roles',jsonb_build_array(role_id)))));
 pr:=(v->>'process_id')::uuid;ver:=(v->>'version_id')::uuid;rev:=rev+1;
 PERFORM public.local_crm_publish_process('fixture-token-3',rev,ver);rev:=rev+1;
 PERFORM public.local_crm_role_grant_set('fixture-token-3',rev,role_id,'tasks.assign',ARRAY['created'],ARRAY[]::uuid[]);rev:=rev+1;
 v:=public.local_crm_wip_employee_rule_save('fixture-token-3',rev,NULL,pr,'Worker A capacity',worker_a,1,true,ARRAY[s,a]);rule_a:=(v->>'id')::uuid;rev:=rev+1;
 v:=public.local_crm_wip_employee_rule_save('fixture-token-3',rev,NULL,pr,'Worker B capacity',worker_b,1,true,ARRAY[a]);rule_b:=(v->>'id')::uuid;rev:=rev+1;
 v:=public.local_crm_board_save('fixture-token-3',rev,NULL,'Stage responsibility fixture board',true,
 jsonb_build_array(jsonb_build_object('id',c1,'name','Start','stage_ids',jsonb_build_array(s)),jsonb_build_object('id',c2,'name','Work','stage_ids',jsonb_build_array(a)),jsonb_build_object('id',c3,'name','Done','stage_ids',jsonb_build_array(e))),ARRAY[role_id]);
 board:=(v->>'id')::uuid;rev:=rev+1;
 SET LOCAL ROLE service_role;
 q1:=(public.local_crm_request_create_once('published-access-staff',gen_random_uuid(),pr,NULL,NULL,'Responsible first','')->>'id')::uuid;
 q2:=(public.local_crm_request_create_once('published-access-staff',gen_random_uuid(),pr,NULL,NULL,'Responsible second','')->>'id')::uuid;
 q3:=(public.local_crm_request_create_once('published-access-staff',gen_random_uuid(),pr,NULL,NULL,'Responsible third','')->>'id')::uuid;
 BEGIN PERFORM public.local_crm_request_responsible_set('published-access-staff',q1,0,worker_a,NULL);RAISE EXCEPTION 'Nonparticipant assigned';EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 PERFORM public.local_crm_request_participant_set('published-access-staff',q1,0,worker_a,true);
 PERFORM public.local_crm_request_participant_set('published-access-staff',q1,1,worker_b,true);
 PERFORM public.local_crm_request_participant_set('published-access-staff',q2,0,worker_a,true);
 PERFORM public.local_crm_request_participant_set('published-access-staff',q2,1,worker_b,true);
 PERFORM public.local_crm_request_participant_set('published-access-staff',q3,0,worker_b,true);
 -- Merely being a participant does not consume any capacity.
 PERFORM public.local_crm_request_responsible_set('published-access-staff',q1,2,worker_a,NULL);
 IF public.local_crm_request_responsible_set('published-access-staff',q1,3,worker_a,NULL)->>'changed' IS DISTINCT FROM 'false' THEN RAISE EXCEPTION 'Responsibility no-op'; END IF;
 BEGIN PERFORM public.local_crm_request_responsible_set('published-access-staff',q2,2,worker_a,NULL);RAISE EXCEPTION 'Assignment bypass';EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'Capacity limit reached' THEN RAISE; END IF; END;
 BEGIN PERFORM public.local_crm_request_responsible_set('published-access-staff',q2,2,worker_a,'Urgent');RAISE EXCEPTION 'Unauthorized assignment override';EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM public.local_crm_request_participant_set('published-access-staff',q1,3,worker_a,false);RAISE EXCEPTION 'Removed responsible participant';EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL; END;
 BEGIN PERFORM public.local_crm_request_responsible_set('published-access-staff',q1,2,NULL,NULL);RAISE EXCEPTION 'Stale assignment';EXCEPTION WHEN serialization_failure THEN NULL; END;
 -- Explicit same-person handoff inside same capacity group is net neutral.
 v:=public.local_crm_request_handoff('published-access-staff',q1,3,a,false,worker_a,NULL);
 IF v->>'stage_responsible_id' IS DISTINCT FROM worker_a::text THEN RAISE EXCEPTION 'Explicit same-person handoff'; END IF;
 -- Board handoff must enforce employee capacity.
 BEGIN PERFORM public.local_crm_board_handoff('published-access-staff',board,q2,c1,c2,2,a,false,worker_a,NULL);RAISE EXCEPTION 'Board handoff bypass';EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'Capacity limit reached' THEN RAISE; END IF; END;
 v:=public.local_crm_board_handoff('published-access-staff',board,q2,c1,c2,2,a,false,worker_b,NULL);
 IF v->>'stage_responsible_id' IS DISTINCT FROM worker_b::text THEN RAISE EXCEPTION 'Board handoff result'; END IF;
 -- Failed handoff stays in original stage with original revision.
 BEGIN PERFORM public.local_crm_request_handoff('published-access-staff',q3,1,a,false,worker_b,NULL);RAISE EXCEPTION 'Direct handoff bypass';EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'Capacity limit reached' THEN RAISE; END IF; END;
 IF public.local_crm_request_detail('published-access-staff',q3)->>'revision' IS DISTINCT FROM '1' OR public.local_crm_request_detail('published-access-staff',q3)->>'stage_id' IS DISTINCT FROM s::text THEN RAISE EXCEPTION 'Failed handoff atomicity'; END IF;
 PERFORM public.local_crm_role_grant_set('fixture-token-3',rev,role_id,'requests.wip_override',ARRAY['created'],ARRAY[]::uuid[]);rev:=rev+1;
 PERFORM public.local_crm_request_handoff('published-access-staff',q3,1,a,false,worker_b,'Approved handoff');
 -- Completion releases responsibility, even through existing endpoint.
 PERFORM public.local_crm_request_transition_checked('published-access-staff',q1,4,e,false);
 IF public.local_crm_request_detail('published-access-staff',q1)->>'stage_responsible_id' IS NOT NULL THEN RAISE EXCEPTION 'Completion retained responsibility'; END IF;
 -- Ordinary clear releases B capacity, then reassign a different worker.
 PERFORM public.local_crm_request_responsible_set('published-access-staff',q2,3,NULL,NULL);
 PERFORM public.local_crm_request_responsible_set('published-access-staff',q2,4,worker_a,NULL);
 BEGIN PERFORM public.local_crm_request_handoff('published-access-staff',q2,5,e,false,worker_a,NULL);RAISE EXCEPTION 'Terminal assignment accepted';EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 PERFORM public.local_crm_request_transition_checked('published-access-staff',q2,5,e,false);
 PERFORM public.local_crm_role_grant_set('fixture-token-3',rev,role_id,'requests.wip_override',ARRAY[]::text[],ARRAY[]::uuid[]);rev:=rev+1;
 RESET ROLE;
 IF (SELECT count(*) FROM private.crm_request_participants WHERE request_id=q1)<>2 THEN RAISE EXCEPTION 'Completion removed participants'; END IF;
 IF NOT EXISTS(SELECT 1 FROM private.crm_wip_override_audit x WHERE x.rule_id=rule_b AND x.request_id=q3 AND x.request_revision=2 AND x.actor_id=staff AND x.reason='Approved handoff') THEN RAISE EXCEPTION 'Employee override audit'; END IF;
 IF NOT EXISTS(SELECT 1 FROM private.crm_request_events x WHERE x.request_id=q1 AND x.revision=5 AND x.changed_fields->>'from_responsible_id'=worker_a::text AND x.changed_fields->>'to_responsible_id' IS NULL) THEN RAISE EXCEPTION 'Responsibility history'; END IF;
 IF EXISTS(SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public' AND p.proname IN ('local_crm_request_responsible_set','local_crm_request_handoff','local_crm_board_handoff','local_crm_wip_employee_rule_save') AND (has_function_privilege('anon',p.oid,'EXECUTE') OR has_function_privilege('authenticated',p.oid,'EXECUTE') OR NOT has_function_privilege('service_role',p.oid,'EXECUTE'))) THEN RAISE EXCEPTION 'Stage responsibility ACL'; END IF;
END $test$;
SELECT 'WIP stage responsibility and handoff assertions passed' AS result;

-- Two independent assignment sessions will compete for Worker A's free slot.
DO $race$
DECLARE pr uuid; worker uuid; q1 uuid; q2 uuid;
BEGIN
 SELECT id INTO STRICT pr FROM private.e1_processes WHERE name='Stage responsibility fixture process';
 SELECT employee_id INTO STRICT worker FROM private.crm_wip_rules WHERE process_id=pr AND name='Worker A capacity';
 q1:=(public.local_crm_request_create_once('published-access-staff',gen_random_uuid(),pr,NULL,NULL,'Employee race A','')->>'id')::uuid;
 q2:=(public.local_crm_request_create_once('published-access-staff',gen_random_uuid(),pr,NULL,NULL,'Employee race B','')->>'id')::uuid;
 PERFORM public.local_crm_request_participant_set('published-access-staff',q1,0,worker,true);
 PERFORM public.local_crm_request_participant_set('published-access-staff',q2,0,worker,true);
END $race$;
