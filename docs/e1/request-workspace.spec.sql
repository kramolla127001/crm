-- Test after organization administration. Dedicated synthetic staff identity.
\ir request-workspace.candidate.sql
DO $test$
DECLARE rev bigint; staff uuid:=gen_random_uuid(); role_id text; v jsonb; pr uuid; ver uuid;
 s uuid:=gen_random_uuid(); e uuid:=gen_random_uuid(); q uuid; hidden uuid; owner_id uuid; page jsonb;
BEGIN
 SELECT a.revision,a.owner_id INTO rev,owner_id FROM private.e1_admin_state a WHERE singleton;
 v:=public.local_crm_role_create('fixture-token-3',rev,'Workspace test role');role_id:=v#>>'{role,slug}';rev:=rev+1;
 INSERT INTO public.app_users(id) VALUES(staff);
 INSERT INTO public.profiles(id,role,active) VALUES(staff,role_id,true);
 INSERT INTO private.app_sessions(token_digest,user_id,expires_at) VALUES(encode(extensions.digest('workspace-staff','sha256'),'hex'),staff,now()+interval '1 hour');
 v:=public.local_crm_process_draft_save('fixture-token-3',rev,null,null,'Workspace test process',jsonb_build_object(
 'stages',jsonb_build_array(jsonb_build_object('id',s,'name','Start','is_initial',true,'is_terminal',false),jsonb_build_object('id',e,'name','End','is_initial',false,'is_terminal',true)),
 'transitions',jsonb_build_array(jsonb_build_object('from_stage_id',s,'to_stage_id',e,'require_description',true,'require_participant',false,'require_confirmation',true,'allowed_roles',jsonb_build_array(role_id)))));
 pr:=(v->>'process_id')::uuid;ver:=(v->>'version_id')::uuid;rev:=rev+1;
 PERFORM public.local_crm_publish_process('fixture-token-3',rev,ver);rev:=rev+1;
 PERFORM public.local_crm_role_grant_set('fixture-token-3',rev,role_id,'tasks.create',ARRAY['created'],ARRAY[]::uuid[]);rev:=rev+1;
 PERFORM public.local_crm_role_grant_set('fixture-token-3',rev,role_id,'tasks.view_details',ARRAY['created'],ARRAY[]::uuid[]);rev:=rev+1;
 PERFORM public.local_crm_role_grant_set('fixture-token-3',rev,role_id,'tasks.edit_description',ARRAY['created'],ARRAY[]::uuid[]);rev:=rev+1;
 PERFORM public.local_crm_role_grant_set('fixture-token-3',rev,role_id,'requests.transition',ARRAY['created'],ARRAY[]::uuid[]);rev:=rev+1;
 INSERT INTO private.crm_requests(title,created_by,process_id,version_id,stage_id) VALUES('Hidden workspace test',owner_id,pr,ver,s) RETURNING id INTO hidden;
 SET LOCAL ROLE service_role;
 v:=public.local_crm_request_create_options('workspace-staff',100,0);
 IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(v->'items') x WHERE x->>'process_id'=pr::text AND x->>'department_id' IS NULL)
 OR EXISTS(SELECT 1 FROM jsonb_array_elements(v->'items') x WHERE x->>'department_id' IS NOT NULL) THEN RAISE EXCEPTION 'option scope'; END IF;
 IF public.local_crm_request_create_options('fixture-token-3',100,0)->'items'<>'[]'::jsonb THEN RAISE EXCEPTION 'implicit owner grant'; END IF;
 v:=public.local_crm_request_create('workspace-staff',pr,null,null,'Workspace first','');q:=(v->>'id')::uuid;
 PERFORM public.local_crm_request_create('workspace-staff',pr,null,null,'Workspace second','');
 page:=public.local_crm_request_list('workspace-staff',1,null);
 IF jsonb_array_length(page->'items')<>1 OR page->>'next_before' IS NULL THEN RAISE EXCEPTION 'pagination'; END IF;
 v:=public.local_crm_request_list('workspace-staff',1,(page->>'next_before')::bigint);
 IF v#>>'{items,0,id}' IS DISTINCT FROM q::text OR v->>'next_before' IS NOT NULL THEN RAISE EXCEPTION 'cursor scope'; END IF;
 v:=public.local_crm_request_detail('workspace-staff',q);
 IF v->>'can_edit_description'<>'true' OR v#>>'{transitions,0,blocked_reason}' IS DISTINCT FROM 'description' OR v#>>'{transitions,0,require_confirmation}'<>'true' THEN RAISE EXCEPTION 'card conditions'; END IF;
 BEGIN
 PERFORM public.local_crm_request_detail('workspace-staff',hidden); RAISE EXCEPTION 'unscoped read'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN
 PERFORM public.local_crm_request_list('invalid',1,null); RAISE EXCEPTION 'invalid session'; EXCEPTION WHEN invalid_authorization_specification THEN NULL; END;
 PERFORM public.local_crm_request_edit_description('workspace-staff',q,0,'Ready');
 v:=public.local_crm_request_detail('workspace-staff',q);
 IF v#>>'{transitions,0,blocked_reason}' IS NOT NULL OR v->>'revision'<>'1' THEN RAISE EXCEPTION 'unblocked card'; END IF;
 PERFORM public.local_crm_request_transition_checked('workspace-staff',q,1,e,true);
 v:=public.local_crm_request_detail('workspace-staff',q);
 IF v->>'terminal'<>'true' OR v->'transitions'<>'[]'::jsonb OR v->>'can_edit_description'<>'false' THEN RAISE EXCEPTION 'terminal card'; END IF;
 RESET ROLE;
 IF EXISTS(SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public' AND p.proname IN ('local_crm_request_list','local_crm_request_detail','local_crm_request_create_options') AND (has_function_privilege('anon',p.oid,'EXECUTE') OR has_function_privilege('authenticated',p.oid,'EXECUTE') OR NOT has_function_privilege('service_role',p.oid,'EXECUTE'))) THEN RAISE EXCEPTION 'ACL'; END IF;
END $test$;
SELECT 'canonical request workspace assertions passed' AS result;
