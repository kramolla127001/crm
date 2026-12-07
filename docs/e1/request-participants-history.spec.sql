-- Isolated tests after canonical workspace.
\ir request-participants-history.candidate.sql
DO $test$
DECLARE rev bigint; staff uuid; target uuid:=gen_random_uuid(); role_id text; q uuid; v jsonb; rqrev bigint;
BEGIN
 SELECT revision INTO rev FROM private.e1_admin_state WHERE singleton;
 staff:=private.local_actor('workspace-staff');
 SELECT role INTO role_id FROM public.profiles WHERE id=staff;
 SELECT id,revision INTO q,rqrev FROM private.crm_requests WHERE created_by=staff AND title='Workspace second';
 IF q IS NULL THEN RAISE EXCEPTION 'missing workspace fixture'; END IF;
 INSERT INTO public.app_users(id) VALUES(target);
 INSERT INTO public.profiles(id,role,active) VALUES(target,role_id,true);
 INSERT INTO private.app_sessions(token_digest,user_id,expires_at) VALUES(encode(extensions.digest('participant-target','sha256'),'hex'),target,now()+interval '1 hour');
 BEGIN
 PERFORM public.local_crm_request_participants('workspace-staff',q,50,0);RAISE EXCEPTION 'implicit assignment permission';EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN
 PERFORM public.local_crm_request_history('workspace-staff',q,50,null);RAISE EXCEPTION 'implicit history permission';EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 PERFORM public.local_crm_role_grant_set('fixture-token-3',rev,role_id,'tasks.assign',ARRAY['created'],ARRAY[]::uuid[]);rev:=rev+1;
 PERFORM public.local_crm_role_grant_set('fixture-token-3',rev,role_id,'history.view',ARRAY['created'],ARRAY[]::uuid[]);rev:=rev+1;
 PERFORM public.local_crm_role_grant_set('fixture-token-3',rev,role_id,'tasks.view_details',ARRAY['created','assigned'],ARRAY[]::uuid[]);rev:=rev+1;
 SET LOCAL ROLE service_role;
 v:=public.local_crm_request_participants('workspace-staff',q,100,0);
 IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(v->'items') x WHERE x->>'id'=target::text AND x->>'can_add'='true')
 OR EXISTS(SELECT 1 FROM jsonb_array_elements(v->'items') x WHERE x->>'id'=staff::text) THEN RAISE EXCEPTION 'candidate selection'; END IF;
 BEGIN
 PERFORM public.local_crm_request_detail('participant-target',q);RAISE EXCEPTION 'unassigned target view';EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN
 PERFORM public.local_crm_request_participant_set('workspace-staff',q,rqrev,staff,true);RAISE EXCEPTION 'self assignment';EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 v:=public.local_crm_request_participant_set('workspace-staff',q,rqrev,target,true);rqrev:=rqrev+1;
 IF v->>'revision' IS DISTINCT FROM rqrev::text OR v->>'changed'<>'true' THEN RAISE EXCEPTION 'add result'; END IF;
 IF public.local_crm_request_detail('participant-target',q)->>'id' IS DISTINCT FROM q::text THEN RAISE EXCEPTION 'assigned view'; END IF;
 BEGIN
 PERFORM public.local_crm_request_history('participant-target',q,50,null);RAISE EXCEPTION 'history without scope';EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN
 PERFORM public.local_crm_request_participant_set('workspace-staff',q,rqrev-1,target,false);RAISE EXCEPTION 'stale assignment';EXCEPTION WHEN serialization_failure THEN NULL; END;
 v:=public.local_crm_request_participant_set('workspace-staff',q,rqrev,target,true);
 IF v->>'changed'<>'false' OR v->>'revision' IS DISTINCT FROM rqrev::text THEN RAISE EXCEPTION 'duplicate assignment'; END IF;
 v:=public.local_crm_request_history('workspace-staff',q,1,null);
 IF v#>>'{items,0,action}' IS DISTINCT FROM 'request.participant.added' OR v->>'next_before' IS DISTINCT FROM rqrev::text THEN RAISE EXCEPTION 'history page'; END IF;
 v:=public.local_crm_request_history('workspace-staff',q,1,rqrev);
 IF v#>>'{items,0,action}' IS DISTINCT FROM 'request.created' THEN RAISE EXCEPTION 'history cursor'; END IF;
 PERFORM public.local_crm_request_participant_set('workspace-staff',q,rqrev,target,false);
 BEGIN
 PERFORM public.local_crm_request_detail('participant-target',q);RAISE EXCEPTION 'revoked view';EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 RESET ROLE;
 IF EXISTS(SELECT 1 FROM private.crm_request_participants WHERE request_id=q AND user_id=target) THEN RAISE EXCEPTION 'removal'; END IF;
 IF (SELECT count(*) FROM private.crm_request_events WHERE request_id=q)<>3 THEN RAISE EXCEPTION 'event count'; END IF;
 IF EXISTS(SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public' AND p.proname IN ('local_crm_request_participants','local_crm_request_participant_set','local_crm_request_history') AND (has_function_privilege('anon',p.oid,'EXECUTE') OR has_function_privilege('authenticated',p.oid,'EXECUTE') OR NOT has_function_privilege('service_role',p.oid,'EXECUTE'))) THEN RAISE EXCEPTION 'ACL'; END IF;
END $test$;
SELECT 'participant and history assertions passed' AS result;
