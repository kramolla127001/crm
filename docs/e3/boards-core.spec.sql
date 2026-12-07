\ir boards-core.candidate.sql
DO $test$
DECLARE rev bigint; staff uuid; outsider uuid; role_id text; owner_id uuid; q uuid; hidden uuid; second uuid; pr uuid; ver uuid;
 s uuid; e uuid; s2 uuid:=gen_random_uuid(); e2 uuid:=gen_random_uuid(); a uuid:=gen_random_uuid(); b uuid:=gen_random_uuid();
 board uuid; other_board uuid; v jsonb; config jsonb; cols jsonb; page jsonb;
BEGIN
 SELECT x.revision,x.owner_id INTO rev,owner_id FROM private.e1_admin_state x WHERE singleton;
 staff:=private.local_actor('published-access-staff');
 outsider:=private.local_actor('participant-target');
 SELECT role INTO role_id FROM public.profiles WHERE id=staff;
 SELECT r.id,r.process_id,r.version_id,r.stage_id INTO q,pr,ver,e FROM private.crm_requests r WHERE r.created_by=staff AND r.title='Published access fixture';
 SELECT id INTO s FROM private.crm_process_stages WHERE version_id=ver AND is_initial;
 IF q IS NULL OR outsider IS NULL OR s IS NULL THEN RAISE EXCEPTION 'Missing board fixtures'; END IF;
 v:=public.local_crm_process_draft_save('fixture-token-3',rev,null,null,'Second board process',jsonb_build_object(
 'stages',jsonb_build_array(jsonb_build_object('id',s2,'name','Start','is_initial',true,'is_terminal',false),jsonb_build_object('id',e2,'name','End','is_initial',false,'is_terminal',true)),
 'transitions',jsonb_build_array(jsonb_build_object('from_stage_id',s2,'to_stage_id',e2,'require_description',false,'require_participant',false,'require_confirmation',false,'allowed_roles',jsonb_build_array(role_id)))));
 PERFORM public.local_crm_publish_process('fixture-token-3',rev+1,(v->>'version_id')::uuid);rev:=rev+2;
 second:=(public.local_crm_request_create_once('published-access-staff',gen_random_uuid(),(v->>'process_id')::uuid,null,null,'Second board request','')->>'id')::uuid;
 INSERT INTO private.crm_requests(title,created_by,process_id,version_id,stage_id) VALUES('Hidden board request',owner_id,pr,ver,e) RETURNING id INTO hidden;
 cols:=jsonb_build_array(jsonb_build_object('id',a,'name','Combined','stage_ids',jsonb_build_array(e,s2)),jsonb_build_object('id',b,'name','Other','stage_ids',jsonb_build_array(s,e2)));
 SET LOCAL ROLE service_role;
 IF public.local_crm_board_list('fixture-token-3',50,0)->>'configuration_revision' IS DISTINCT FROM rev::text THEN RAISE EXCEPTION 'empty owner revision'; END IF;
 v:=public.local_crm_board_save('fixture-token-3',rev,null,'Combined board',true,cols,ARRAY[role_id]);board:=(v->>'id')::uuid;rev:=rev+1;
 config:=public.local_crm_board_get('fixture-token-3',board);
 IF config->>'configuration_revision' IS DISTINCT FROM rev::text OR jsonb_array_length(config#>'{columns,0,stage_ids}')<>2 THEN RAISE EXCEPTION 'owner board config'; END IF;
 v:=public.local_crm_board_get('published-access-staff',board);
 IF v ? 'allowed_roles' OR v ? 'configuration_revision' OR (v#>'{columns,0}') ? 'stage_ids' THEN RAISE EXCEPTION 'viewer metadata leak'; END IF;
 IF public.local_crm_board_list('participant-target',50,0)->'items' IS DISTINCT FROM '[]'::jsonb THEN RAISE EXCEPTION 'ungranted board listed'; END IF;
 BEGIN
 PERFORM public.local_crm_board_get('participant-target',board);RAISE EXCEPTION 'ungranted board read';EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN
 PERFORM public.local_crm_board_save('published-access-staff',rev,board,'Forbidden',true,cols,ARRAY[role_id]);RAISE EXCEPTION 'nonowner save';EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 page:=public.local_crm_board_cards('published-access-staff',board,a,1,null);
 IF page#>>'{items,0,id}' IS DISTINCT FROM second::text OR page->>'next_before' IS NULL THEN RAISE EXCEPTION 'card ordering/pagination'; END IF;
 page:=public.local_crm_board_cards('published-access-staff',board,a,1,(page->>'next_before')::bigint);
 IF page#>>'{items,0,id}' IS DISTINCT FROM q::text OR page->>'next_before' IS NOT NULL THEN RAISE EXCEPTION 'scoped cards across processes'; END IF;
 IF public.local_crm_board_cards('fixture-token-3',board,a,50,null)->'items' IS DISTINCT FROM '[]'::jsonb THEN RAISE EXCEPTION 'implicit owner card access'; END IF;
 BEGIN
 PERFORM public.local_crm_board_save('fixture-token-3',rev-1,board,'Stale',true,cols,ARRAY[role_id]);RAISE EXCEPTION 'stale save';EXCEPTION WHEN serialization_failure THEN NULL; END;
 BEGIN
 PERFORM public.local_crm_board_save('fixture-token-3',rev,board,'Duplicate stage',true,cols||jsonb_build_array(jsonb_build_object('id',gen_random_uuid(),'name','Duplicate','stage_ids',jsonb_build_array(e))),ARRAY[role_id]);RAISE EXCEPTION 'duplicate stage';EXCEPTION WHEN unique_violation THEN NULL; END;
 IF public.local_crm_board_get('fixture-token-3',board) IS DISTINCT FROM config THEN RAISE EXCEPTION 'failed replacement not atomic'; END IF;
 v:=public.local_crm_board_save('fixture-token-3',rev,null,'Other board',true,cols,ARRAY[role_id]);other_board:=(v->>'id')::uuid;rev:=rev+1;
 v:=public.local_crm_board_save('fixture-token-3',rev,board,'Combined board',false,cols,ARRAY[role_id]);rev:=rev+1;
 BEGIN
 PERFORM public.local_crm_board_cards('published-access-staff',board,a,50,null);RAISE EXCEPTION 'inactive board read';EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 IF jsonb_array_length(public.local_crm_board_cards('published-access-staff',other_board,a,50,null)->'items')<>2 THEN RAISE EXCEPTION 'other board affected'; END IF;
 RESET ROLE;
 IF (SELECT count(*) FROM private.crm_requests WHERE id IN (q,hidden,second))<>3 THEN RAISE EXCEPTION 'board mutated requests'; END IF;
 IF EXISTS(SELECT 1 FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='private' AND c.relname IN ('crm_boards','crm_board_columns','crm_board_stage_map','crm_board_role_grants') AND (NOT c.relrowsecurity OR has_table_privilege('anon',c.oid,'SELECT,INSERT,UPDATE,DELETE') OR has_table_privilege('authenticated',c.oid,'SELECT,INSERT,UPDATE,DELETE') OR has_table_privilege('service_role',c.oid,'SELECT,INSERT,UPDATE,DELETE'))) THEN RAISE EXCEPTION 'table ACL'; END IF;
 IF EXISTS(SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public' AND p.proname IN ('local_crm_board_save','local_crm_board_list','local_crm_board_get','local_crm_board_cards') AND (has_function_privilege('anon',p.oid,'EXECUTE') OR has_function_privilege('authenticated',p.oid,'EXECUTE') OR NOT has_function_privilege('service_role',p.oid,'EXECUTE'))) THEN RAISE EXCEPTION 'RPC ACL'; END IF;
END $test$;
SELECT 'canonical board assertions passed' AS result;
