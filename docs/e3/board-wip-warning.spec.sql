\ir board-wip-warning.candidate.sql
DO $test$
DECLARE rev bigint; board uuid; col uuid; pr uuid; ver uuid; stage uuid; owner_id uuid; staff uuid; role_id text; cols jsonb; v jsonb; rule_page jsonb;
BEGIN
 SELECT x.revision,x.owner_id INTO STRICT rev,owner_id FROM private.e1_admin_state x WHERE singleton;
 staff:=private.local_actor('published-access-staff');
 SELECT role INTO STRICT role_id FROM public.profiles WHERE id=staff;
 SELECT id INTO STRICT board FROM private.crm_boards WHERE name='WIP integration board';
 SELECT c.id INTO STRICT col FROM private.crm_board_columns c WHERE c.board_id=board AND c.name='Start';
 SELECT r.process_id,r.version_id,r.stage_id INTO STRICT pr,ver,stage FROM private.crm_requests r WHERE r.title='WIP third';
 -- Isolated fixture only: one hidden active request in addition to the visible card.
 INSERT INTO private.crm_requests(title,created_by,process_id,version_id,stage_id) VALUES('WIP hidden warning fixture',owner_id,pr,ver,stage);
 SET LOCAL ROLE service_role;
 rule_page:=public.local_crm_wip_rules('fixture-token-3',pr,1,0);
 IF jsonb_array_length(rule_page->'items')<>1 OR rule_page->>'next_offset' IS DISTINCT FROM '1'
 OR (rule_page#>'{items,0}') ? 'lock_epoch' OR (rule_page#>'{items,0}') ? 'occupancy' THEN RAISE EXCEPTION 'Invalid capacity config page'; END IF;
 BEGIN PERFORM public.local_crm_wip_rules('published-access-staff',pr,50,0);RAISE EXCEPTION 'Nonowner capacity config read';EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM public.local_crm_board_wip_warning_set('published-access-staff',rev,board,col,1);RAISE EXCEPTION 'Nonowner warning edit';EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM public.local_crm_board_wip_warning_set('fixture-token-3',rev-1,board,col,1);RAISE EXCEPTION 'Stale warning edit';EXCEPTION WHEN serialization_failure THEN NULL; END;
 BEGIN PERFORM public.local_crm_board_wip_warning_set('fixture-token-3',rev,board,col,0);RAISE EXCEPTION 'Invalid warning accepted';EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 PERFORM public.local_crm_board_wip_warning_set('fixture-token-3',rev,board,col,2);rev:=rev+1;
 v:=public.local_crm_board_wip_warnings('published-access-staff',board);
 IF v ? 'configuration_revision' OR v#>>'{items,0,visible_active_count}' IS DISTINCT FROM '1'
 OR v#>>'{items,0,warning}' IS DISTINCT FROM 'false' THEN RAISE EXCEPTION 'Hidden occupancy leak'; END IF;
 v:=public.local_crm_board_wip_warnings('fixture-token-3',board);
 IF v#>>'{items,0,visible_active_count}' IS DISTINCT FROM '0' THEN RAISE EXCEPTION 'Implicit owner visibility'; END IF;
 BEGIN PERFORM public.local_crm_board_wip_warnings('participant-target',board);RAISE EXCEPTION 'Unauthorized warning read';EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 PERFORM public.local_crm_board_wip_warning_set('fixture-token-3',rev,board,col,1);rev:=rev+1;
 IF public.local_crm_board_wip_warnings('published-access-staff',board)#>>'{items,0,warning}' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Warning not active'; END IF;
 IF public.local_crm_board_wip_warning_set('fixture-token-3',rev,board,col,1)->>'configuration_revision' IS DISTINCT FROM rev::text THEN RAISE EXCEPTION 'No-op warning changed revision'; END IF;
 cols:=public.local_crm_board_get('fixture-token-3',board)->'columns';
 PERFORM public.local_crm_board_save('fixture-token-3',rev,board,'WIP integration board',true,cols,ARRAY[role_id]);rev:=rev+1;
 IF public.local_crm_board_wip_warnings('published-access-staff',board)#>>'{items,0,warning_limit}' IS DISTINCT FROM '1' THEN RAISE EXCEPTION 'Retained column warning lost'; END IF;
 -- Remove the initial column mapping from this projection, not the workflow.
 PERFORM public.local_crm_board_save('fixture-token-3',rev,board,'WIP integration board',true,cols-0,ARRAY[role_id]);rev:=rev+1;
 RESET ROLE;
 IF EXISTS(SELECT 1 FROM private.crm_board_columns c WHERE c.board_id=board AND c.id=col)
 OR (SELECT count(*) FROM private.crm_wip_rules r WHERE r.process_id=pr AND r.active)<>2 THEN RAISE EXCEPTION 'Projection removal changed hard capacity'; END IF;
 IF has_function_privilege('anon','public.local_crm_board_wip_warnings(text,uuid)','EXECUTE') OR has_function_privilege('authenticated','public.local_crm_board_wip_warning_set(text,bigint,uuid,uuid,integer)','EXECUTE') OR NOT has_function_privilege('service_role','public.local_crm_wip_rules(text,uuid,integer,integer)','EXECUTE') THEN RAISE EXCEPTION 'Warning RPC ACL'; END IF;
END $test$;
SELECT 'WIP nonblocking board warning assertions passed' AS result;
