\ir multi-responsibility.candidate.sql
DO $test$
DECLARE rev bigint; staff uuid; worker_a uuid; worker_b uuid; role_id text; v jsonb; pr uuid; ver uuid;
 s uuid:=gen_random_uuid(); a uuid:=gen_random_uuid(); e uuid:=gen_random_uuid();
 q1 uuid; q2 uuid; op uuid:=gen_random_uuid(); rule_a uuid; rule_b uuid; global_rule uuid; before_count bigint; ids uuid[];
BEGIN
 SELECT revision INTO STRICT rev FROM private.e1_admin_state WHERE singleton;
 staff:=private.local_actor('published-access-staff');
 SELECT role INTO STRICT role_id FROM public.profiles WHERE id=staff;
 SELECT employee_id INTO STRICT worker_a FROM private.crm_wip_rules WHERE name='Worker A capacity';
 SELECT employee_id INTO STRICT worker_b FROM private.crm_wip_rules WHERE name='Worker B capacity';
 ids:=ARRAY(SELECT x FROM unnest(ARRAY[worker_a,worker_b]) x ORDER BY x);
 -- The old fixture must migrate without changing canonical revision/history.
 IF NOT EXISTS(SELECT 1 FROM private.crm_request_responsibles z JOIN private.crm_requests q ON q.id=z.request_id WHERE q.title='Responsible third' AND z.user_id=worker_b AND q.revision=2) THEN RAISE EXCEPTION 'Existing responsibility lost'; END IF;
 v:=public.local_crm_process_draft_save('fixture-token-3',rev,NULL,NULL,'Multiple responsibility fixture',jsonb_build_object(
 'stages',jsonb_build_array(jsonb_build_object('id',s,'name','Start','is_initial',true,'is_terminal',false,'responsible_required',true),jsonb_build_object('id',a,'name','Work','is_initial',false,'is_terminal',false,'responsible_required',true),jsonb_build_object('id',e,'name','Done','is_initial',false,'is_terminal',true,'responsible_required',false)),
 'transitions',jsonb_build_array(jsonb_build_object('from_stage_id',s,'to_stage_id',a,'require_description',false,'require_participant',false,'require_confirmation',false,'allowed_roles',jsonb_build_array(role_id)),jsonb_build_object('from_stage_id',a,'to_stage_id',e,'require_description',false,'require_participant',false,'require_confirmation',false,'allowed_roles',jsonb_build_array(role_id)))));
 pr:=(v->>'process_id')::uuid;ver:=(v->>'version_id')::uuid;rev:=rev+1;
 IF v#>>'{stages,0,responsible_required}' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Stage requirement not stored'; END IF;
 PERFORM public.local_crm_publish_process('fixture-token-3',rev,ver);rev:=rev+1;
 v:=public.local_crm_wip_employee_rule_save('fixture-token-3',rev,NULL,pr,'Multi A',worker_a,1,true,ARRAY[s,a]);rule_a:=(v->>'id')::uuid;rev:=rev+1;
 v:=public.local_crm_wip_employee_rule_save('fixture-token-3',rev,NULL,pr,'Multi B',worker_b,1,true,ARRAY[s,a]);rule_b:=(v->>'id')::uuid;rev:=rev+1;
 v:=public.local_crm_wip_rule_save('fixture-token-3',rev,NULL,pr,'Multi global','global',NULL,NULL,2,true,ARRAY[s,a]);global_rule:=(v->>'id')::uuid;rev:=rev+1;
 SET LOCAL ROLE service_role;
 BEGIN PERFORM public.local_crm_request_create_once('published-access-staff',gen_random_uuid(),pr,NULL,NULL,'Invalid empty initial','');RAISE EXCEPTION 'Required initial accepted empty';EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM public.local_crm_request_create_with_responsibles('published-access-staff',gen_random_uuid(),pr,NULL,NULL,'Duplicate initial','',ARRAY[worker_a,worker_a],NULL);RAISE EXCEPTION 'Duplicate list accepted';EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 v:=public.local_crm_request_create_with_responsibles('published-access-staff',op,pr,NULL,NULL,'Multi first','',ARRAY[worker_b,worker_a],NULL);q1:=(v->>'id')::uuid;
 IF v->'stage_responsible_ids' IS DISTINCT FROM to_jsonb(ids) OR v->>'revision' IS DISTINCT FROM '0' THEN RAISE EXCEPTION 'Atomic creation list'; END IF;
 v:=public.local_crm_request_create_with_responsibles('published-access-staff',op,pr,NULL,NULL,'Multi first','',ARRAY[worker_a,worker_b],NULL);
 IF v->>'replayed' IS DISTINCT FROM 'true' OR v->>'id' IS DISTINCT FROM q1::text THEN RAISE EXCEPTION 'Unordered set not idempotent'; END IF;
 BEGIN PERFORM public.local_crm_request_create_with_responsibles('published-access-staff',op,pr,NULL,NULL,'Multi first','',ARRAY[worker_a],NULL);RAISE EXCEPTION 'Changed receipt accepted';EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM public.local_crm_request_create_with_responsibles('published-access-staff',gen_random_uuid(),pr,NULL,NULL,'Denied multi second','',ARRAY[worker_b,worker_a],NULL);RAISE EXCEPTION 'Personal capacity bypass';EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'Capacity limit reached' THEN RAISE;END IF; END;
 BEGIN PERFORM public.local_crm_request_responsibles_set('published-access-staff',q1,0,ARRAY[]::uuid[],NULL);RAISE EXCEPTION 'Required assignment cleared';EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM public.local_crm_request_participant_set('published-access-staff',q1,0,worker_b,false);RAISE EXCEPTION 'Responsible participant removed';EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL; END;
 IF public.local_crm_request_responsibles_set('published-access-staff',q1,0,ARRAY[worker_b,worker_a],NULL)->>'changed' IS DISTINCT FROM 'false' THEN RAISE EXCEPTION 'Same set changed revision'; END IF;
 BEGIN PERFORM public.local_crm_request_transition_checked('published-access-staff',q1,0,a,false);RAISE EXCEPTION 'Required target ordinary transition accepted';EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 v:=public.local_crm_request_handoff_many('published-access-staff',q1,0,a,false,ARRAY[worker_a,worker_b],NULL);
 IF v->'stage_responsible_ids' IS DISTINCT FROM to_jsonb(ids) THEN RAISE EXCEPTION 'Net-neutral handoff failed'; END IF;
 PERFORM public.local_crm_role_grant_set('fixture-token-3',rev,role_id,'requests.wip_override',ARRAY['created'],ARRAY[]::uuid[]);rev:=rev+1;
 q2:=(public.local_crm_request_create_with_responsibles('published-access-staff',gen_random_uuid(),pr,NULL,NULL,'Multi second','',ids,'Approved multi override')->>'id')::uuid;
 v:=public.local_crm_request_detail('published-access-staff',q1);
 IF jsonb_array_length(v->'stage_responsibles')<>2 OR v->>'responsible_required' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Multi detail projection'; END IF;
 BEGIN PERFORM public.local_crm_request_handoff_many('published-access-staff',q1,1,e,false,ids,NULL);RAISE EXCEPTION 'Terminal retained responsibility';EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 PERFORM public.local_crm_request_transition_checked('published-access-staff',q1,1,e,false);
 IF public.local_crm_request_detail('published-access-staff',q1)->'stage_responsible_ids' IS DISTINCT FROM '[]'::jsonb THEN RAISE EXCEPTION 'Terminal did not release all responsibility'; END IF;
 PERFORM public.local_crm_role_grant_set('fixture-token-3',rev,role_id,'requests.wip_override',ARRAY[]::text[],ARRAY[]::uuid[]);
 RESET ROLE;
 IF (SELECT count(*) FROM private.crm_wip_override_audit WHERE request_id=q2)<>2 OR EXISTS(SELECT 1 FROM private.crm_wip_override_audit WHERE request_id=q2 AND rule_id=global_rule) THEN RAISE EXCEPTION 'Global capacity must count one request, personal capacity separately'; END IF;
 IF (SELECT count(*) FROM private.crm_request_participants WHERE request_id=q1)<>2 OR EXISTS(SELECT 1 FROM private.crm_request_responsibles WHERE request_id=q1) THEN RAISE EXCEPTION 'Completion removed participants or retained responsibility'; END IF;
 IF EXISTS(SELECT 1 FROM private.crm_requests WHERE title IN ('Invalid empty initial','Duplicate initial','Denied multi second')) THEN RAISE EXCEPTION 'Failed creation partially persisted'; END IF;
 IF EXISTS(SELECT 1 FROM information_schema.columns WHERE table_schema='private' AND table_name='crm_requests' AND column_name='stage_responsible_id') THEN RAISE EXCEPTION 'Two responsibility sources'; END IF;
 IF has_table_privilege('service_role','private.crm_request_responsibles','SELECT,INSERT,UPDATE,DELETE') OR has_table_privilege('authenticated','private.crm_request_responsibles','SELECT,INSERT,UPDATE,DELETE') OR has_table_privilege('anon','private.crm_request_responsibles','SELECT,INSERT,UPDATE,DELETE') THEN RAISE EXCEPTION 'Direct responsibility ACL'; END IF;
END $test$;
SELECT 'Multi responsibility and mandatory stage assertions passed' AS result;

DO $extra$
DECLARE rev bigint; staff uuid; role_id text; worker_a uuid; worker_b uuid; pr uuid; ver uuid; s uuid; a uuid; e uuid; q uuid; board uuid; c1 uuid:=gen_random_uuid();c2 uuid:=gen_random_uuid();c3 uuid:=gen_random_uuid(); v jsonb; ids uuid[];
BEGIN
 SELECT revision INTO STRICT rev FROM private.e1_admin_state WHERE singleton;
 staff:=private.local_actor('published-access-staff'); SELECT role INTO STRICT role_id FROM public.profiles WHERE id=staff;
 SELECT id INTO STRICT pr FROM private.e1_processes WHERE name='Multiple responsibility fixture';
 SELECT id INTO STRICT ver FROM private.crm_process_versions WHERE process_id=pr;
 SELECT id INTO STRICT s FROM private.crm_process_stages WHERE version_id=ver AND is_initial;
 SELECT id INTO STRICT a FROM private.crm_process_stages WHERE version_id=ver AND name='Work';
 SELECT id INTO STRICT e FROM private.crm_process_stages WHERE version_id=ver AND is_terminal;
 SELECT employee_id INTO STRICT worker_a FROM private.crm_wip_rules WHERE name='Multi A';
 SELECT employee_id INTO STRICT worker_b FROM private.crm_wip_rules WHERE name='Multi B';
 ids:=ARRAY(SELECT x FROM unnest(ARRAY[worker_a,worker_b]) x ORDER BY x);
 SELECT id INTO STRICT q FROM private.crm_requests WHERE title='Multi second';
 v:=public.local_crm_board_save('fixture-token-3',rev,NULL,'Multi responsibility board',true,
 jsonb_build_array(jsonb_build_object('id',c1,'name','Start','stage_ids',jsonb_build_array(s)),jsonb_build_object('id',c2,'name','Work','stage_ids',jsonb_build_array(a)),jsonb_build_object('id',c3,'name','Done','stage_ids',jsonb_build_array(e))),ARRAY[role_id]); board:=(v->>'id')::uuid;rev:=rev+1;
 -- A database invariant is also enforced if a privileged maintenance write
 -- accidentally clears the entire required set without a workflow command.
 BEGIN
  DELETE FROM private.crm_request_responsibles WHERE request_id=q;
  SET CONSTRAINTS ALL IMMEDIATE;
  RAISE EXCEPTION 'Deferred required-stage invariant bypass';
 EXCEPTION WHEN check_violation THEN NULL; END;
 SET CONSTRAINTS ALL DEFERRED;
 SET LOCAL ROLE service_role;
 v:=public.local_crm_request_create_responsible_options('published-access-staff',pr,NULL,NULL,100,0);
 IF v->>'responsible_required' IS DISTINCT FROM 'true' OR v->>'can_assign' IS DISTINCT FROM 'true'
 OR NOT EXISTS(SELECT 1 FROM jsonb_array_elements(v->'items') x WHERE x->>'id'=worker_a::text)
 OR NOT EXISTS(SELECT 1 FROM jsonb_array_elements(v->'items') x WHERE x->>'id'=worker_b::text)
 OR EXISTS(SELECT 1 FROM jsonb_array_elements(v->'items') x WHERE x->>'id'=staff::text) THEN RAISE EXCEPTION 'Initial assignment options scope'; END IF;
 PERFORM public.local_crm_role_grant_set('fixture-token-3',rev,role_id,'tasks.assign',ARRAY[]::text[],ARRAY[]::uuid[]);rev:=rev+1;
 v:=public.local_crm_request_create_responsible_options('published-access-staff',pr,NULL,NULL,100,0);
 IF v->>'can_assign' IS DISTINCT FROM 'false' OR v->'items' IS DISTINCT FROM '[]'::jsonb THEN RAISE EXCEPTION 'Initial directory disclosed without assign'; END IF;
 BEGIN PERFORM public.local_crm_request_create_with_responsibles('published-access-staff',gen_random_uuid(),pr,NULL,NULL,'Unauthorized multi create','',ids,NULL);RAISE EXCEPTION 'Initial assignment without grant';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 PERFORM public.local_crm_role_grant_set('fixture-token-3',rev,role_id,'tasks.assign',ARRAY['created'],ARRAY[]::uuid[]);rev:=rev+1;
 v:=public.local_crm_board_move_options('published-access-staff',board,q,c1,0);
 IF v#>>'{choices,0,responsible_required}' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Board missing mandatory target'; END IF;
 BEGIN PERFORM public.local_crm_board_move('published-access-staff',board,q,c1,c2,0,a,false);RAISE EXCEPTION 'Ordinary board move bypassed mandatory assignment';EXCEPTION WHEN invalid_parameter_value THEN NULL;END;
 v:=public.local_crm_board_handoff_many('published-access-staff',board,q,c1,c2,0,a,false,ids,NULL);
 IF v->'stage_responsible_ids' IS DISTINCT FROM to_jsonb(ids) THEN RAISE EXCEPTION 'Board multiple handoff'; END IF;
 PERFORM public.local_crm_request_responsibles_set('published-access-staff',q,1,ARRAY[worker_b],NULL);
 PERFORM public.local_crm_board_move('published-access-staff',board,q,c2,c3,2,e,false);
 RESET ROLE;
 IF EXISTS(SELECT 1 FROM private.crm_request_responsibles WHERE request_id=q) OR EXISTS(SELECT 1 FROM private.crm_requests WHERE title='Unauthorized multi create') THEN RAISE EXCEPTION 'Board completion or denied creation atomicity';END IF;
END $extra$;
SELECT 'Multi responsibility directory, deferred invariant and board assertions passed' AS result;
