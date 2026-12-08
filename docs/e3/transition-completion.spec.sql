\ir transition-completion.candidate.sql
DO $test$
DECLARE rev bigint; staff uuid; worker_a uuid; worker_b uuid; role_id text; v jsonb; pr uuid; ver uuid;
 s uuid:=gen_random_uuid(); a uuid:=gen_random_uuid(); b uuid:=gen_random_uuid(); e uuid:=gen_random_uuid();
 q uuid; q2 uuid; ids uuid[]; graph jsonb; st jsonb; history_count bigint;
BEGIN
 SELECT revision INTO STRICT rev FROM private.e1_admin_state WHERE singleton;
 staff:=private.local_actor('published-access-staff');
 SELECT role INTO STRICT role_id FROM public.profiles WHERE id=staff;
 SELECT employee_id INTO STRICT worker_a FROM private.crm_wip_rules WHERE name='Worker A capacity';
 SELECT employee_id INTO STRICT worker_b FROM private.crm_wip_rules WHERE name='Worker B capacity';
 ids:=ARRAY(SELECT x FROM unnest(ARRAY[worker_a,worker_b]) x ORDER BY x);
 INSERT INTO private.app_sessions(token_digest,user_id,expires_at) VALUES
 (encode(extensions.digest('completion-fixture-a','sha256'),'hex'),worker_a,now()+interval '1 hour'),
 (encode(extensions.digest('completion-fixture-b','sha256'),'hex'),worker_b,now()+interval '1 hour');
 graph:=jsonb_build_object('stages',jsonb_build_array(
 jsonb_build_object('id',s,'name','Start','is_initial',true,'is_terminal',false,'responsible_required',true),
 jsonb_build_object('id',a,'name','Work','is_initial',false,'is_terminal',false,'responsible_required',true),
 jsonb_build_object('id',b,'name','Review','is_initial',false,'is_terminal',false,'responsible_required',true),
 jsonb_build_object('id',e,'name','Done','is_initial',false,'is_terminal',true,'responsible_required',false)),
 'transitions',jsonb_build_array(
 jsonb_build_object('from_stage_id',s,'to_stage_id',a,'require_description',false,'require_participant',false,'require_confirmation',false,'allowed_roles',jsonb_build_array(role_id),'completion_mode','all','completion_count',null),
 jsonb_build_object('from_stage_id',s,'to_stage_id',e,'require_description',false,'require_participant',false,'require_confirmation',false,'allowed_roles',jsonb_build_array(role_id),'completion_mode','one','completion_count',null),
 jsonb_build_object('from_stage_id',a,'to_stage_id',b,'require_description',false,'require_participant',false,'require_confirmation',false,'allowed_roles',jsonb_build_array(role_id),'completion_mode','count','completion_count',2),
 jsonb_build_object('from_stage_id',b,'to_stage_id',e,'require_description',false,'require_participant',false,'require_confirmation',false,'allowed_roles',jsonb_build_array(role_id),'completion_mode','none','completion_count',null)));
 BEGIN
  PERFORM public.local_crm_process_draft_save('fixture-token-3',rev,NULL,NULL,'Invalid quorum fixture',jsonb_set(graph,'{transitions,2,completion_count}','0'));
  RAISE EXCEPTION 'Invalid threshold accepted';
 EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 v:=public.local_crm_process_draft_save('fixture-token-3',rev,NULL,NULL,'Completion fixture',graph);
 pr:=(v->>'process_id')::uuid;ver:=(v->>'version_id')::uuid;rev:=rev+1;
 IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(v->'transitions') x WHERE x->>'completion_mode'='count' AND x->>'completion_count'='2') THEN RAISE EXCEPTION 'Quorum not saved'; END IF;
 PERFORM public.local_crm_publish_process('fixture-token-3',rev,ver);rev:=rev+1;
 PERFORM public.local_crm_role_grant_set('fixture-token-3',rev,role_id,'tasks.view_details',ARRAY['created','assigned'],ARRAY[]::uuid[]);rev:=rev+1;
 PERFORM public.local_crm_role_grant_set('fixture-token-3',rev,role_id,'tasks.edit_description',ARRAY['created'],ARRAY[]::uuid[]);rev:=rev+1;
 PERFORM public.local_crm_role_grant_set('fixture-token-3',rev,role_id,'requests.approve_transition',ARRAY['assigned'],ARRAY[]::uuid[]);rev:=rev+1;
 PERFORM public.local_crm_role_grant_set('fixture-token-3',rev,role_id,'requests.wip_override',ARRAY['created'],ARRAY[]::uuid[]);rev:=rev+1;
 SET LOCAL ROLE service_role;
 q:=(public.local_crm_request_create_with_responsibles('published-access-staff',gen_random_uuid(),pr,NULL,NULL,'Completion fixture request','',ids,NULL)->>'id')::uuid;
 BEGIN PERFORM public.local_crm_request_transition_approval_set('published-access-staff',q,0,a,true);RAISE EXCEPTION 'Nonresponsible approved';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN PERFORM public.local_crm_request_handoff_many('published-access-staff',q,0,a,false,ids,'WIP override is not completion override');RAISE EXCEPTION 'Quorum bypassed';EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'Transition approval quorum not reached' THEN RAISE;END IF;END;
 v:=public.local_crm_request_detail('completion-fixture-a',q);
 IF jsonb_array_length(v->'completion_options')<>2 THEN RAISE EXCEPTION 'Approver without transition grant needs separate projection';END IF;
 v:=public.local_crm_request_transition_approval_set('completion-fixture-a',q,0,a,true);
 IF v#>>'{completion,confirmed}' IS DISTINCT FROM '1' OR v#>>'{completion,ready}' IS DISTINCT FROM 'false' THEN RAISE EXCEPTION 'All quorum prematurely ready';END IF;
 IF public.local_crm_request_transition_approval_set('completion-fixture-a',q,1,a,true)->>'changed' IS DISTINCT FROM 'false' THEN RAISE EXCEPTION 'Duplicate approval changed revision';END IF;
 BEGIN PERFORM public.local_crm_request_transition_approval_set('completion-fixture-b',q,0,a,true);RAISE EXCEPTION 'Stale approval accepted';EXCEPTION WHEN serialization_failure THEN NULL;END;
 v:=public.local_crm_request_transition_approval_set('completion-fixture-b',q,1,a,true);
 IF v#>>'{completion,ready}' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'All quorum not ready';END IF;
 -- Votes on Work do not authorize a different edge.
 BEGIN PERFORM public.local_crm_request_transition_checked('published-access-staff',q,2,e,false);RAISE EXCEPTION 'Cross-edge vote reused';EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'Transition approval quorum not reached' THEN RAISE;END IF;END;
 PERFORM public.local_crm_request_transition_approval_set('completion-fixture-b',q,2,a,false);
 BEGIN PERFORM public.local_crm_request_handoff_many('published-access-staff',q,3,a,false,ids,NULL);RAISE EXCEPTION 'Withdrawn vote counted';EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'Transition approval quorum not reached' THEN RAISE;END IF;END;
 PERFORM public.local_crm_request_transition_approval_set('completion-fixture-b',q,3,a,true);
 -- Revalidation of active permission, not historical grant.
 PERFORM public.local_crm_role_grant_set('fixture-token-3',rev,role_id,'requests.approve_transition',ARRAY[]::text[],ARRAY[]::uuid[]);rev:=rev+1;
 BEGIN PERFORM public.local_crm_request_handoff_many('published-access-staff',q,4,a,false,ids,NULL);RAISE EXCEPTION 'Revoked approver grant counted';EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'Transition approval quorum not reached' THEN RAISE;END IF;END;
 PERFORM public.local_crm_role_grant_set('fixture-token-3',rev,role_id,'requests.approve_transition',ARRAY['assigned'],ARRAY[]::uuid[]);rev:=rev+1;
 PERFORM public.local_crm_request_edit_description('published-access-staff',q,4,'Changed');
 v:=public.local_crm_request_detail('completion-fixture-a',q);
 IF EXISTS(SELECT 1 FROM jsonb_array_elements(v->'completion_options') x WHERE x#>>'{completion,confirmed}'<>'0') THEN RAISE EXCEPTION 'Content change retained votes'; END IF;
 PERFORM public.local_crm_request_transition_approval_set('completion-fixture-a',q,5,a,true);
 PERFORM public.local_crm_request_responsibles_set('published-access-staff',q,6,ARRAY[worker_a],NULL);
 v:=public.local_crm_request_detail('completion-fixture-a',q);
 IF EXISTS(SELECT 1 FROM jsonb_array_elements(v->'completion_options') x WHERE x#>>'{completion,confirmed}'<>'0') THEN RAISE EXCEPTION 'Assignment change retained vote'; END IF;
 PERFORM public.local_crm_request_responsibles_set('published-access-staff',q,7,ids,NULL);
 PERFORM public.local_crm_request_transition_approval_set('completion-fixture-a',q,8,a,true);
 PERFORM public.local_crm_request_transition_approval_set('completion-fixture-b',q,9,a,true);
 PERFORM public.local_crm_request_handoff_many('published-access-staff',q,10,a,false,ids,NULL);
 PERFORM public.local_crm_request_transition_approval_set('completion-fixture-a',q,11,b,true);
 BEGIN PERFORM public.local_crm_request_handoff_many('published-access-staff',q,12,b,false,ids,NULL);RAISE EXCEPTION 'Count quorum bypass';EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'Transition approval quorum not reached' THEN RAISE;END IF;END;
 PERFORM public.local_crm_request_transition_approval_set('completion-fixture-b',q,12,b,true);
 PERFORM public.local_crm_request_handoff_many('published-access-staff',q,13,b,false,ids,NULL);
 PERFORM public.local_crm_request_transition_checked('published-access-staff',q,14,e,false);
 q2:=(public.local_crm_request_create_with_responsibles('published-access-staff',gen_random_uuid(),pr,NULL,NULL,'One approval fixture','',ids,NULL)->>'id')::uuid;
 PERFORM public.local_crm_request_transition_approval_set('completion-fixture-a',q2,0,e,true);
 PERFORM public.local_crm_request_transition_checked('published-access-staff',q2,1,e,false);
 RESET ROLE;
 IF EXISTS(SELECT 1 FROM private.crm_request_transition_approvals WHERE request_id IN(q,q2)) THEN RAISE EXCEPTION 'Active approvals survived transition';END IF;
 IF NOT EXISTS(SELECT 1 FROM private.crm_request_events WHERE request_id=q AND action='request.transition.approval_withdrawn') OR NOT EXISTS(SELECT 1 FROM private.crm_request_events WHERE request_id=q AND action='request.transitioned' AND changed_fields->>'completion_mode'='count' AND changed_fields->>'completion_confirmed'='2') THEN RAISE EXCEPTION 'Approval audit missing';END IF;
 IF has_table_privilege('service_role','private.crm_request_transition_approvals','SELECT,INSERT,UPDATE,DELETE') OR has_table_privilege('authenticated','private.crm_request_transition_approvals','SELECT,INSERT,UPDATE,DELETE') OR has_table_privilege('anon','private.crm_request_transition_approvals','SELECT,INSERT,UPDATE,DELETE') THEN RAISE EXCEPTION 'Direct approval ACL'; END IF;
END $test$;
SELECT 'Configurable transition completion and approval lifecycle assertions passed' AS result;

DO $extra$
DECLARE rev bigint; staff uuid; role_id text; worker_a uuid; worker_b uuid; pr uuid; ver uuid; s uuid; a uuid; b uuid; e uuid; ids uuid[];
 board uuid; c1 uuid:=gen_random_uuid();c2 uuid:=gen_random_uuid();c3 uuid:=gen_random_uuid();c4 uuid:=gen_random_uuid();q uuid; v jsonb; op uuid; finish uuid:=gen_random_uuid();start_id uuid:=gen_random_uuid();
BEGIN
 SELECT revision INTO STRICT rev FROM private.e1_admin_state WHERE singleton;
 staff:=private.local_actor('published-access-staff');SELECT role INTO STRICT role_id FROM public.profiles WHERE id=staff;
 SELECT employee_id INTO STRICT worker_a FROM private.crm_wip_rules WHERE name='Worker A capacity';
 SELECT employee_id INTO STRICT worker_b FROM private.crm_wip_rules WHERE name='Worker B capacity';
 ids:=ARRAY(SELECT x FROM unnest(ARRAY[worker_a,worker_b]) x ORDER BY x);
 SELECT id INTO STRICT pr FROM private.e1_processes WHERE name='Completion fixture';
 SELECT id INTO STRICT ver FROM private.crm_process_versions WHERE process_id=pr;
 SELECT id INTO STRICT s FROM private.crm_process_stages WHERE version_id=ver AND is_initial;
 SELECT id INTO STRICT a FROM private.crm_process_stages WHERE version_id=ver AND name='Work';
 SELECT id INTO STRICT b FROM private.crm_process_stages WHERE version_id=ver AND name='Review';
 SELECT id INTO STRICT e FROM private.crm_process_stages WHERE version_id=ver AND is_terminal;
 v:=public.local_crm_board_save('fixture-token-3',rev,NULL,'Completion fixture board',true,
 jsonb_build_array(jsonb_build_object('id',c1,'name','Start','stage_ids',jsonb_build_array(s)),jsonb_build_object('id',c2,'name','Work','stage_ids',jsonb_build_array(a)),jsonb_build_object('id',c3,'name','Review','stage_ids',jsonb_build_array(b)),jsonb_build_object('id',c4,'name','Done','stage_ids',jsonb_build_array(e))),ARRAY[role_id]);
 board:=(v->>'id')::uuid;rev:=rev+1;
 SET LOCAL ROLE service_role;
 q:=(public.local_crm_request_create_with_responsibles('published-access-staff',gen_random_uuid(),pr,NULL,NULL,'Board approval fixture','',ids,NULL)->>'id')::uuid;
 v:=public.local_crm_board_move_options('published-access-staff',board,q,c1,0);
 IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(v->'choices') x WHERE x->>'to_stage_id'=e::text AND x->>'blocked_reason'='completion' AND x#>>'{completion,required}'='1') THEN RAISE EXCEPTION 'Board missing quorum projection';END IF;
 BEGIN PERFORM public.local_crm_board_move('published-access-staff',board,q,c1,c4,0,e,false);RAISE EXCEPTION 'Board bypassed quorum';EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'Transition approval quorum not reached' THEN RAISE;END IF;END;
 PERFORM public.local_crm_request_transition_approval_set('completion-fixture-a',q,0,e,true);
 BEGIN PERFORM public.local_crm_board_move('completion-fixture-a',board,q,c1,c4,1,e,false);RAISE EXCEPTION 'Approver acquired transition grant';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 v:=public.local_crm_board_move_options('published-access-staff',board,q,c1,1);
 IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(v->'choices') x WHERE x->>'to_stage_id'=e::text AND x->>'blocked_reason' IS NULL AND x#>>'{completion,ready}'='true') THEN RAISE EXCEPTION 'Board ready state missing';END IF;
 PERFORM public.local_crm_board_move('published-access-staff',board,q,c1,c4,1,e,false);
 q:=(public.local_crm_request_create_with_responsibles('published-access-staff',gen_random_uuid(),pr,NULL,NULL,'Completion race fixture','',ids,NULL)->>'id')::uuid;
 RESET ROLE;
 v:=public.local_crm_process_draft_save('fixture-token-3',rev,NULL,NULL,'Empty all quorum fixture',jsonb_build_object(
 'stages',jsonb_build_array(jsonb_build_object('id',start_id,'name','Start','is_initial',true,'is_terminal',false),jsonb_build_object('id',finish,'name','Done','is_initial',false,'is_terminal',true)),
 'transitions',jsonb_build_array(jsonb_build_object('from_stage_id',start_id,'to_stage_id',finish,'require_description',false,'require_participant',false,'require_confirmation',false,'allowed_roles',jsonb_build_array(role_id),'completion_mode','all','completion_count',null))));
 op:=(v->>'process_id')::uuid;ver:=(v->>'version_id')::uuid;rev:=rev+1;
 PERFORM public.local_crm_publish_process('fixture-token-3',rev,ver);
 SET LOCAL ROLE service_role;
 q:=(public.local_crm_request_create_once('published-access-staff',gen_random_uuid(),op,NULL,NULL,'Empty approval fixture','')->>'id')::uuid;
 v:=public.local_crm_request_detail('published-access-staff',q);
 IF v#>>'{transitions,0,completion,ready}' IS DISTINCT FROM 'false' OR v#>>'{transitions,0,completion,required}' IS DISTINCT FROM '1' THEN RAISE EXCEPTION 'Vacuous all quorum';END IF;
 BEGIN PERFORM public.local_crm_request_transition_checked('published-access-staff',q,0,finish,false);RAISE EXCEPTION 'Empty all quorum passed';EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'Transition approval quorum not reached' THEN RAISE;END IF;END;
 RESET ROLE;
END $extra$;
SELECT 'Completion board parity and non-vacuous all quorum assertions passed' AS result;
