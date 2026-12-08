\ir wip-audit.candidate.sql
DO $audit$
DECLARE v_revision bigint; v_staff uuid; v_role text; v_request uuid; v_other uuid; v_empty uuid; v_worker uuid; v_result jsonb; v_page jsonb; v_prior text[];
BEGIN
 SELECT revision INTO STRICT v_revision FROM private.e1_admin_state WHERE singleton;
 v_staff:=private.local_actor('published-access-staff');
 SELECT role INTO STRICT v_role FROM public.profiles WHERE id=v_staff;
 SELECT id INTO STRICT v_request FROM private.crm_requests WHERE title='WIP second';
 SELECT id INTO STRICT v_other FROM private.crm_requests WHERE title='Responsible third';
 SELECT id INTO STRICT v_empty FROM private.crm_requests WHERE title='WIP third';
 SELECT stage_responsible_id INTO STRICT v_worker FROM private.crm_requests WHERE id=v_other;
 -- Separate permission, no owner or override bypass, no seed grants.
 IF EXISTS(SELECT 1 FROM private.e1_role_permissions WHERE permission_key='requests.wip_audit_view') THEN RAISE EXCEPTION 'Unexpected audit grant'; END IF;
 SET LOCAL ROLE service_role;
 BEGIN PERFORM public.local_crm_request_wip_audit('published-access-staff',v_request,20,NULL);RAISE EXCEPTION 'Audit without permission';EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM public.local_crm_request_wip_audit('fixture-token-3',v_request,20,NULL);RAISE EXCEPTION 'Owner audit bypass';EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 v_result:=public.local_crm_request_detail('published-access-staff',v_other);
 IF v_result->>'stage_responsible_name' IS NULL OR v_result->>'stage_responsible_id' IS DISTINCT FROM v_worker::text OR v_result->>'can_view_wip_audit' IS DISTINCT FROM 'false' OR v_result->>'can_override_wip' IS DISTINCT FROM 'false' THEN RAISE EXCEPTION 'Responsibility detail metadata'; END IF;
 IF v_result->>'stage_responsible_needs_review' IS DISTINCT FROM 'false' THEN RAISE EXCEPTION 'Eligible responsible flagged'; END IF;
 IF v_result#>>'{transitions,0,terminal}' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Terminal metadata missing'; END IF;
 PERFORM public.local_crm_role_grant_set('fixture-token-3',v_revision,v_role,'requests.wip_override',ARRAY['created'],ARRAY[]::uuid[]);v_revision:=v_revision+1;
 BEGIN PERFORM public.local_crm_request_wip_audit('published-access-staff',v_request,20,NULL);RAISE EXCEPTION 'Override implies audit access';EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 PERFORM public.local_crm_role_grant_set('fixture-token-3',v_revision,v_role,'requests.wip_override',ARRAY[]::text[],ARRAY[]::uuid[]);v_revision:=v_revision+1;
 PERFORM public.local_crm_role_grant_set('fixture-token-3',v_revision,v_role,'requests.wip_audit_view',ARRAY['assigned'],ARRAY[]::uuid[]);v_revision:=v_revision+1;
 BEGIN PERFORM public.local_crm_request_wip_audit('published-access-staff',v_request,20,NULL);RAISE EXCEPTION 'Audit scope bypass';EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 PERFORM public.local_crm_role_grant_set('fixture-token-3',v_revision,v_role,'requests.wip_audit_view',ARRAY['created'],ARRAY[]::uuid[]);v_revision:=v_revision+1;
 v_page:=public.local_crm_request_wip_audit('published-access-staff',v_request,1,NULL);
 IF jsonb_array_length(v_page->'items')<>1 OR v_page#>>'{items,0,revision}' IS DISTINCT FROM '1'
 OR v_page#>>'{items,0,reason}' IS DISTINCT FROM 'Approved urgent work' OR v_page#>>'{items,0,action}' IS DISTINCT FROM 'request.transitioned'
 OR v_page->>'next_before' IS DISTINCT FROM '1' THEN RAISE EXCEPTION 'Audit first page'; END IF;
 IF (v_page#>'{items,0}') - ARRAY['revision','actor_name','reason','created_at','action'] <> '{}'::jsonb THEN RAISE EXCEPTION 'Audit reveals internal fields'; END IF;
 v_page:=public.local_crm_request_wip_audit('published-access-staff',v_request,1,1);
 IF jsonb_array_length(v_page->'items')<>1 OR v_page#>>'{items,0,revision}' IS DISTINCT FROM '0'
 OR v_page#>>'{items,0,reason}' IS DISTINCT FROM 'Approved urgent intake' OR v_page#>>'{items,0,action}' IS DISTINCT FROM 'request.created'
 OR v_page->>'next_before' IS NOT NULL THEN RAISE EXCEPTION 'Audit revision zero lost'; END IF;
 IF jsonb_array_length(public.local_crm_request_wip_audit('published-access-staff',v_empty,20,NULL)->'items')<>0 THEN RAISE EXCEPTION 'Audit not request-local'; END IF;
 BEGIN PERFORM public.local_crm_request_wip_audit('published-access-staff',v_request,0,NULL);RAISE EXCEPTION 'Audit invalid limit';EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM public.local_crm_request_wip_audit('published-access-staff',v_request,20,0);RAISE EXCEPTION 'Audit invalid cursor';EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM public.local_crm_request_wip_audit('published-access-staff',gen_random_uuid(),20,NULL);RAISE EXCEPTION 'Audit missing request allowed';EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 IF public.local_crm_request_detail('published-access-staff',v_request)->>'can_view_wip_audit' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Audit capability absent'; END IF;
 PERFORM public.local_crm_role_grant_set('fixture-token-3',v_revision,v_role,'tasks.view_details',ARRAY[]::text[],ARRAY[]::uuid[]);v_revision:=v_revision+1;
 BEGIN PERFORM public.local_crm_request_wip_audit('published-access-staff',v_request,20,NULL);RAISE EXCEPTION 'Audit without request view';EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 PERFORM public.local_crm_role_grant_set('fixture-token-3',v_revision,v_role,'tasks.view_details',ARRAY['created'],ARRAY[]::uuid[]);v_revision:=v_revision+1;
 PERFORM public.local_crm_role_grant_set('fixture-token-3',v_revision,v_role,'requests.wip_audit_view',ARRAY[]::text[],ARRAY[]::uuid[]);
 BEGIN PERFORM public.local_crm_request_wip_audit('published-access-staff',v_request,20,NULL);RAISE EXCEPTION 'Revoked audit access';EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 RESET ROLE;
 -- Simulate employee deactivation in disposable fixtures only. Do not silently
 -- clear responsibility, alter revision or free the employee capacity bucket.
 UPDATE public.profiles SET active=false WHERE id=v_worker;
 SET LOCAL ROLE service_role;
 v_result:=public.local_crm_request_detail('published-access-staff',v_other);
 IF v_result->>'stage_responsible_needs_review' IS DISTINCT FROM 'true' OR v_result->>'stage_responsible_id' IS DISTINCT FROM v_worker::text OR v_result->>'revision' IS DISTINCT FROM '2' THEN RAISE EXCEPTION 'Inactive responsibility must remain visible for reassignment'; END IF;
 BEGIN PERFORM public.local_crm_request_responsible_set('published-access-staff',v_other,2,v_worker,NULL);RAISE EXCEPTION 'Inactive employee assigned';EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 RESET ROLE;
 UPDATE public.profiles SET active=true WHERE id=v_worker;
 IF public.local_crm_request_detail('published-access-staff',v_other)->>'stage_responsible_needs_review' IS DISTINCT FROM 'false' THEN RAISE EXCEPTION 'Reactivated employee still flagged'; END IF;
 IF has_function_privilege('anon','public.local_crm_request_wip_audit(text,uuid,integer,bigint)','EXECUTE') OR has_function_privilege('authenticated','public.local_crm_request_wip_audit(text,uuid,integer,bigint)','EXECUTE') OR NOT has_function_privilege('service_role','public.local_crm_request_wip_audit(text,uuid,integer,bigint)','EXECUTE') THEN RAISE EXCEPTION 'Audit ACL'; END IF;
END $audit$;
SELECT 'WIP scoped audit and detail metadata assertions passed' AS result;

-- Actual overlapping rules generate several internal rows for one override;
-- the scoped request projection must expose exactly one operation.
DO $overlap$
DECLARE rev bigint; role_id text; pr uuid; stage uuid; q uuid; page jsonb;
BEGIN
 SELECT revision INTO STRICT rev FROM private.e1_admin_state WHERE singleton;
 SELECT role INTO STRICT role_id FROM public.profiles WHERE id=private.local_actor('published-access-staff');
 SELECT process_id,stage_id INTO STRICT pr,stage FROM private.crm_requests WHERE title='WIP third';
 PERFORM public.local_crm_wip_rule_save('fixture-token-3',rev,NULL,pr,'Audit overlap capacity','global',NULL,NULL,1,true,ARRAY[stage]);rev:=rev+1;
 PERFORM public.local_crm_role_grant_set('fixture-token-3',rev,role_id,'requests.wip_override',ARRAY['created'],ARRAY[]::uuid[]);rev:=rev+1;
 PERFORM public.local_crm_role_grant_set('fixture-token-3',rev,role_id,'requests.wip_audit_view',ARRAY['created'],ARRAY[]::uuid[]);rev:=rev+1;
 SET LOCAL ROLE service_role;
 q:=(public.local_crm_request_create_once_override('published-access-staff',gen_random_uuid(),pr,NULL,NULL,'Audit overlap fixture','','Approved overlapping limits')->>'id')::uuid;
 page:=public.local_crm_request_wip_audit('published-access-staff',q,1,NULL);
 IF jsonb_array_length(page->'items')<>1 OR page#>>'{items,0,revision}' IS DISTINCT FROM '0' OR page->>'next_before' IS NOT NULL OR page#>>'{items,0,reason}' IS DISTINCT FROM 'Approved overlapping limits' THEN RAISE EXCEPTION 'Duplicate audit operations'; END IF;
 PERFORM public.local_crm_role_grant_set('fixture-token-3',rev,role_id,'requests.wip_override',ARRAY[]::text[],ARRAY[]::uuid[]);rev:=rev+1;
 PERFORM public.local_crm_role_grant_set('fixture-token-3',rev,role_id,'requests.wip_audit_view',ARRAY[]::text[],ARRAY[]::uuid[]);
 RESET ROLE;
 IF (SELECT count(*) FROM private.crm_wip_override_audit WHERE request_id=q)<>2 THEN RAISE EXCEPTION 'Overlap fixture did not exceed both rules'; END IF;
END $overlap$;
SELECT 'WIP overlapping audit projection assertions passed' AS result;

-- Disable a rule after its employee becomes ineligible without deleting it
-- or changing any request assignment, audit event, or capacity geometry.
DO $lifecycle$
DECLARE rev bigint; r private.crm_wip_rules%ROWTYPE; ids uuid[]; q uuid; v jsonb; prior jsonb;
BEGIN
 SELECT revision INTO STRICT rev FROM private.e1_admin_state WHERE singleton;
 SELECT * INTO STRICT r FROM private.crm_wip_rules WHERE name='Worker B capacity';
 SELECT array_agg(stage_id ORDER BY stage_id) INTO ids FROM private.crm_wip_rule_stages WHERE rule_id=r.id;
 SELECT id INTO STRICT q FROM private.crm_requests WHERE title='Responsible third';
 prior:=private.crm_wip_rule_config(r.id);
 UPDATE public.profiles SET active=false WHERE id=r.employee_id;
 SET LOCAL ROLE service_role;
 BEGIN
  PERFORM public.local_crm_wip_employee_rule_save('fixture-token-3',rev,r.id,r.process_id,r.name,r.employee_id,r.capacity,true,ids);
  RAISE EXCEPTION 'Inactive target activation allowed';
 EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN
  PERFORM public.local_crm_wip_employee_rule_save('fixture-token-3',rev,r.id,r.process_id,r.name,r.employee_id,r.capacity+1,false,ids);
  RAISE EXCEPTION 'Inactive target geometry edit allowed';
 EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN
  PERFORM public.local_crm_wip_employee_rule_save('published-access-staff',rev,r.id,r.process_id,r.name,r.employee_id,r.capacity,false,ids);
  RAISE EXCEPTION 'Nonowner disabled rule';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN
  PERFORM public.local_crm_wip_employee_rule_save('fixture-token-3',rev-1,r.id,r.process_id,r.name,r.employee_id,r.capacity,false,ids);
  RAISE EXCEPTION 'Stale deactivation';
 EXCEPTION WHEN serialization_failure THEN NULL; END;
 v:=public.local_crm_wip_employee_rule_save('fixture-token-3',rev,r.id,r.process_id,r.name,r.employee_id,r.capacity,false,ids);rev:=rev+1;
 IF v->>'configuration_revision' IS DISTINCT FROM rev::text OR v->>'active' IS DISTINCT FROM 'false' OR (v-'active'-'configuration_revision') IS DISTINCT FROM (prior-'active') THEN RAISE EXCEPTION 'Deactivation changed geometry'; END IF;
 v:=public.local_crm_wip_employee_rule_save('fixture-token-3',rev,r.id,r.process_id,r.name,r.employee_id,r.capacity,false,ids);
 IF v->>'configuration_revision' IS DISTINCT FROM rev::text THEN RAISE EXCEPTION 'No-op deactivation changed revision'; END IF;
 BEGIN
  PERFORM public.local_crm_wip_employee_rule_save('fixture-token-3',rev,r.id,r.process_id,r.name,r.employee_id,r.capacity,true,ids);
  RAISE EXCEPTION 'Ineligible employee rule reactivated';
 EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 RESET ROLE;
 IF NOT EXISTS(SELECT 1 FROM private.crm_requests WHERE id=q AND stage_responsible_id=r.employee_id AND revision=2) THEN RAISE EXCEPTION 'Deactivation changed responsibility'; END IF;
 IF NOT EXISTS(SELECT 1 FROM private.e1_admin_audit WHERE revision=rev AND action='wip.rule.save') THEN RAISE EXCEPTION 'Deactivation missing audit'; END IF;
 UPDATE public.profiles SET active=true WHERE id=r.employee_id;
 PERFORM public.local_crm_wip_employee_rule_save('fixture-token-3',rev,r.id,r.process_id,r.name,r.employee_id,r.capacity,true,ids);
END $lifecycle$;
SELECT 'WIP unavailable target deactivation assertions passed' AS result;

-- Exercise actual organizational membership and business-role mutations in
-- isolated fixtures; no real authentication, employee or deployment involved.
DO $org_lifecycle$
DECLARE rev bigint; staff uuid; worker uuid; role_id text; pr uuid; d uuid; t uuid; q uuid; v jsonb; page jsonb;
BEGIN
 SELECT revision INTO STRICT rev FROM private.e1_admin_state WHERE singleton;
 staff:=private.local_actor('published-access-staff');
 SELECT role INTO STRICT role_id FROM public.profiles WHERE id=staff;
 SELECT process_id,employee_id INTO STRICT pr,worker FROM private.crm_wip_rules WHERE name='Worker B capacity';
 v:=public.local_crm_org_unit_save('fixture-token-3',rev,'department',NULL,NULL,'Responsibility lifecycle department');d:=(v->>'id')::uuid;rev:=rev+1;
 v:=public.local_crm_org_unit_save('fixture-token-3',rev,'team',NULL,d,'Responsibility lifecycle team');t:=(v->>'id')::uuid;rev:=rev+1;
 PERFORM public.local_crm_org_membership_set('fixture-token-3',rev,'team',t,worker,true);rev:=rev+1;
 PERFORM public.local_crm_role_grant_set('fixture-token-3',rev,role_id,'tasks.create',ARRAY['all'],ARRAY[]::uuid[]);rev:=rev+1;
 SET LOCAL ROLE service_role;
 q:=(public.local_crm_request_create_once('published-access-staff',gen_random_uuid(),pr,d,t,'Responsibility lifecycle request','')->>'id')::uuid;
 PERFORM public.local_crm_request_participant_set('published-access-staff',q,0,worker,true);
 PERFORM public.local_crm_request_responsible_set('published-access-staff',q,1,worker,NULL);
 page:=public.local_crm_request_participants('published-access-staff',q,100,0);
 IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(page->'items') x WHERE x->>'id'=worker::text AND x->>'assigned'='true' AND x->>'can_be_responsible'='true') THEN RAISE EXCEPTION 'Eligible participant hint missing'; END IF;
 PERFORM public.local_crm_org_membership_set('fixture-token-3',rev,'team',t,worker,false);rev:=rev+1;
 v:=public.local_crm_request_detail('published-access-staff',q);
 page:=public.local_crm_request_participants('published-access-staff',q,100,0);
 IF v->>'stage_responsible_needs_review' IS DISTINCT FROM 'true' OR v->>'stage_responsible_id' IS DISTINCT FROM worker::text OR v->>'revision' IS DISTINCT FROM '2'
 OR NOT EXISTS(SELECT 1 FROM jsonb_array_elements(page->'items') x WHERE x->>'id'=worker::text AND x->>'assigned'='true' AND x->>'can_be_responsible'='false') THEN RAISE EXCEPTION 'Membership revocation lost responsibility or eligibility hint'; END IF;
 BEGIN PERFORM public.local_crm_request_responsible_set('published-access-staff',q,2,worker,NULL);RAISE EXCEPTION 'Revoked member reassigned';EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 PERFORM public.local_crm_org_membership_set('fixture-token-3',rev,'team',t,worker,true);rev:=rev+1;
 IF public.local_crm_request_detail('published-access-staff',q)->>'stage_responsible_needs_review' IS DISTINCT FROM 'false' THEN RAISE EXCEPTION 'Restored membership still flagged'; END IF;
 PERFORM public.local_crm_employee_role_set('fixture-token-3',rev,worker,NULL);rev:=rev+1;
 IF public.local_crm_request_detail('published-access-staff',q)->>'stage_responsible_needs_review' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Pending role not flagged'; END IF;
 PERFORM public.local_crm_employee_role_set('fixture-token-3',rev,worker,role_id);rev:=rev+1;
 IF public.local_crm_request_detail('published-access-staff',q)->>'stage_responsible_needs_review' IS DISTINCT FROM 'false' THEN RAISE EXCEPTION 'Restored role still flagged'; END IF;
 PERFORM public.local_crm_role_grant_set('fixture-token-3',rev,role_id,'tasks.create',ARRAY['created'],ARRAY[]::uuid[]);
 RESET ROLE;
 UPDATE public.app_users SET locked_permanently=true WHERE id=worker;
 SET LOCAL ROLE service_role;
 IF public.local_crm_request_detail('published-access-staff',q)->>'stage_responsible_needs_review' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Locked employee not flagged'; END IF;
 BEGIN PERFORM public.local_crm_request_responsible_set('published-access-staff',q,2,worker,NULL);RAISE EXCEPTION 'Locked employee reassigned';EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 RESET ROLE;
 UPDATE public.app_users SET locked_permanently=false WHERE id=worker;
 IF public.local_crm_request_detail('published-access-staff',q)->>'stage_responsible_needs_review' IS DISTINCT FROM 'false' THEN RAISE EXCEPTION 'Unlocked employee still flagged'; END IF;
 IF (SELECT count(*) FROM private.crm_request_events WHERE request_id=q)<>3 OR NOT EXISTS(SELECT 1 FROM private.crm_requests WHERE id=q AND stage_responsible_id=worker AND revision=2) THEN RAISE EXCEPTION 'Lifecycle altered canonical request or its history'; END IF;
END $org_lifecycle$;
SELECT 'WIP membership role and account eligibility lifecycle assertions passed' AS result;

-- Separate unassigned request for independent account/profile lock contention.
DO $race$
DECLARE pr uuid; worker uuid; q uuid;
BEGIN
 SELECT process_id,employee_id INTO STRICT pr,worker FROM private.crm_wip_rules WHERE name='Worker B capacity';
 q:=(public.local_crm_request_create_once('published-access-staff',gen_random_uuid(),pr,NULL,NULL,'Eligibility race request','')->>'id')::uuid;
 PERFORM public.local_crm_request_participant_set('published-access-staff',q,0,worker,true);
END $race$;

-- Pure disposable fixture: verify that a revoked session cannot mutate an
-- existing request, including a no-op assignment; no live auth flow.
DO $actor$
DECLARE q uuid; d text:=encode(extensions.digest('published-access-staff','sha256'),'hex');
BEGIN
 SELECT id INTO STRICT q FROM private.crm_requests WHERE title='Eligibility race request';
 UPDATE private.app_sessions SET revoked_at=now() WHERE token_digest=d;
 SET LOCAL ROLE service_role;
 BEGIN
  PERFORM public.local_crm_request_responsible_set('published-access-staff',q,1,NULL,NULL);
  RAISE EXCEPTION 'Revoked session accepted';
 EXCEPTION WHEN invalid_authorization_specification THEN NULL; END;
 RESET ROLE;
 UPDATE private.app_sessions SET revoked_at=NULL WHERE token_digest=d;
 IF NOT EXISTS(SELECT 1 FROM private.crm_requests WHERE id=q AND revision=1 AND stage_responsible_id IS NULL) THEN RAISE EXCEPTION 'Revoked session modified request'; END IF;
 IF has_function_privilege('anon','private.crm_lock_mutation_actor(text)','EXECUTE') OR has_function_privilege('authenticated','private.crm_lock_mutation_actor(text)','EXECUTE') OR has_function_privilege('service_role','private.crm_lock_mutation_actor(text)','EXECUTE') THEN RAISE EXCEPTION 'Mutation actor helper exposed'; END IF;
END $actor$;
SELECT 'Canonical mutation actor revocation and ACL assertions passed' AS result;
