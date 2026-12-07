\ir board-move.candidate.sql
DO $test$
DECLARE rev bigint; staff uuid; owner_id uuid; role_id text; pr uuid; ver uuid; s uuid; e uuid; q uuid; blocked uuid; hidden uuid; board uuid; inactive uuid; a uuid:=gen_random_uuid(); b uuid:=gen_random_uuid(); other_stage uuid; v jsonb; cols jsonb;
BEGIN
 SELECT x.revision,x.owner_id INTO rev,owner_id FROM private.e1_admin_state x WHERE singleton;
 staff:=private.local_actor('published-access-staff');
 SELECT role INTO role_id FROM public.profiles WHERE id=staff;
 SELECT process_id,version_id,stage_id INTO pr,ver,e FROM private.crm_requests WHERE created_by=staff AND title='Published access fixture';
 SELECT id INTO s FROM private.crm_process_stages WHERE version_id=ver AND is_initial;
 SELECT r.stage_id INTO other_stage FROM private.crm_requests r WHERE r.title='Second board request';
 IF s IS NULL OR e IS NULL OR other_stage IS NULL THEN RAISE EXCEPTION 'Missing move fixtures'; END IF;
 q:=(public.local_crm_request_create_once('published-access-staff',gen_random_uuid(),pr,null,null,'Move fixture','Ready')->>'id')::uuid;
 blocked:=(public.local_crm_request_create_once('published-access-staff',gen_random_uuid(),pr,null,null,'Blocked move fixture','')->>'id')::uuid;
 INSERT INTO private.crm_requests(title,created_by,process_id,version_id,stage_id) VALUES('Hidden move fixture',owner_id,pr,ver,s) RETURNING id INTO hidden;
 cols:=jsonb_build_array(jsonb_build_object('id',a,'name','Start','stage_ids',jsonb_build_array(s)),jsonb_build_object('id',b,'name','Combined','stage_ids',jsonb_build_array(e,other_stage)));
 v:=public.local_crm_board_save('fixture-token-3',rev,null,'Move board',true,cols,ARRAY[role_id]);board:=(v->>'id')::uuid;rev:=rev+1;
 v:=public.local_crm_board_save('fixture-token-3',rev,null,'Inactive move board',false,cols,ARRAY[role_id]);inactive:=(v->>'id')::uuid;rev:=rev+1;
 SET LOCAL ROLE service_role;
 v:=public.local_crm_board_move_options('published-access-staff',board,q,a,0);
 IF jsonb_array_length(v->'choices')<>1 OR v#>>'{choices,0,to_stage_id}' IS DISTINCT FROM e::text OR v#>>'{choices,0,column_id}' IS DISTINCT FROM b::text OR v#>>'{choices,0,require_confirmation}' IS DISTINCT FROM 'true'
 THEN RAISE EXCEPTION 'Incorrect move projection'; END IF;
 IF public.local_crm_board_move_options('published-access-staff',board,blocked,a,0)#>>'{choices,0,blocked_reason}' IS DISTINCT FROM 'description' THEN RAISE EXCEPTION 'Missing condition'; END IF;
 BEGIN PERFORM public.local_crm_board_move_options('participant-target',board,q,a,0);RAISE EXCEPTION 'Board access bypass';EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM public.local_crm_board_move_options('published-access-staff',board,hidden,a,0);RAISE EXCEPTION 'Hidden request options';EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM public.local_crm_board_move('fixture-token-3',board,q,a,b,0,e,true);RAISE EXCEPTION 'Implicit owner move';EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM public.local_crm_board_move('published-access-staff',inactive,q,a,b,0,e,true);RAISE EXCEPTION 'Inactive board move';EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM public.local_crm_board_move('published-access-staff',board,q,b,b,0,e,true);RAISE EXCEPTION 'Wrong source';EXCEPTION WHEN serialization_failure THEN NULL; END;
 BEGIN PERFORM public.local_crm_board_move('published-access-staff',board,q,a,a,0,e,true);RAISE EXCEPTION 'Wrong target';EXCEPTION WHEN serialization_failure THEN NULL; END;
 BEGIN PERFORM public.local_crm_board_move('published-access-staff',board,q,a,b,0,other_stage,true);RAISE EXCEPTION 'Cross-version move';EXCEPTION WHEN serialization_failure THEN NULL; END;
 BEGIN PERFORM public.local_crm_board_move('published-access-staff',board,q,a,b,1,e,true);RAISE EXCEPTION 'Stale move';EXCEPTION WHEN serialization_failure THEN NULL; END;
 BEGIN PERFORM public.local_crm_board_move('published-access-staff',board,q,a,b,0,e,false);RAISE EXCEPTION 'Confirmation bypass';EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM public.local_crm_board_move('published-access-staff',board,blocked,a,b,0,e,true);RAISE EXCEPTION 'Condition bypass';EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 PERFORM public.local_crm_transition_access_set('fixture-token-3',rev,ver,s,e,ARRAY[]::text[]);rev:=rev+1;
 IF public.local_crm_board_move_options('published-access-staff',board,q,a,0)->'choices' IS DISTINCT FROM '[]'::jsonb THEN RAISE EXCEPTION 'Revoked choice shown'; END IF;
 BEGIN PERFORM public.local_crm_board_move('published-access-staff',board,q,a,b,0,e,true);RAISE EXCEPTION 'Revoked edge bypass';EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 PERFORM public.local_crm_transition_access_set('fixture-token-3',rev,ver,s,e,ARRAY[role_id]);rev:=rev+1;
 v:=public.local_crm_board_move('published-access-staff',board,q,a,b,0,e,true);
 IF v->>'revision' IS DISTINCT FROM '1' OR v->>'stage_id' IS DISTINCT FROM e::text THEN RAISE EXCEPTION 'Move result'; END IF;
 BEGIN PERFORM public.local_crm_board_move('published-access-staff',board,q,a,b,0,e,true);RAISE EXCEPTION 'Duplicate move';EXCEPTION WHEN serialization_failure THEN NULL; END;
 IF public.local_crm_board_move_options('published-access-staff',board,q,b,1)->'choices' IS DISTINCT FROM '[]'::jsonb THEN RAISE EXCEPTION 'Terminal choices'; END IF;
 RESET ROLE;
 IF (SELECT count(*) FROM private.crm_request_events WHERE request_id=q)<>2 OR (SELECT count(*) FROM private.crm_request_events WHERE request_id=blocked)<>1 THEN RAISE EXCEPTION 'Duplicate or rejected event'; END IF;
 IF EXISTS(SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public' AND p.proname IN ('local_crm_board_move','local_crm_board_move_options') AND (has_function_privilege('anon',p.oid,'EXECUTE') OR has_function_privilege('authenticated',p.oid,'EXECUTE') OR NOT has_function_privilege('service_role',p.oid,'EXECUTE'))) THEN RAISE EXCEPTION 'Move ACL'; END IF;
END $test$;
SELECT 'canonical board move assertions passed' AS result;
