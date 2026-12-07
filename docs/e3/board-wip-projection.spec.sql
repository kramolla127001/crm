-- Internal projection assertions in the disposable integration fixture.
\ir board-wip-projection.candidate.sql
DO $test$
DECLARE q private.crm_requests%ROWTYPE; src uuid; target uuid; own uuid; b1 uuid; b2 uuid; b3 uuid;
 c1 uuid:=gen_random_uuid();c2 uuid:=gen_random_uuid();c3 uuid:=gen_random_uuid();c4 uuid:=gen_random_uuid();
 old_total bigint;old_live bigint;new_total bigint;new_live bigint; terminal boolean;
BEGIN
 SELECT * INTO STRICT q FROM private.crm_requests WHERE title='Published access fixture';
 SELECT id INTO STRICT src FROM private.crm_process_stages WHERE version_id=q.version_id AND is_initial;
 SELECT id INTO STRICT target FROM private.crm_process_stages WHERE version_id=q.version_id AND is_terminal;
 IF src=target THEN RAISE EXCEPTION 'Invalid WIP fixture'; END IF;
 SELECT owner_id INTO STRICT own FROM private.e1_admin_state WHERE singleton;
 INSERT INTO private.crm_boards(name) VALUES('WIP projection aggregate fixture') RETURNING id INTO b1;
 INSERT INTO private.crm_boards(name) VALUES('WIP projection split fixture') RETURNING id INTO b2;
 INSERT INTO private.crm_boards(name,active) VALUES('WIP projection inactive fixture',false) RETURNING id INTO b3;
 INSERT INTO private.crm_board_columns(board_id,id,name,position) VALUES
 (b1,c1,'Both',0),(b2,c2,'Source',0),(b2,c3,'Target',1),(b3,c4,'Inactive',0);
 INSERT INTO private.crm_board_stage_map(board_id,column_id,stage_id) VALUES
 (b1,c1,src),(b1,c1,target),(b2,c2,src),(b2,c3,target),(b3,c4,target);
 SELECT total_count,nonterminal_count INTO old_total,old_live FROM private.crm_board_wip_occupancy(b1,c1);
 -- Count increments independently of user visibility and filters.
 INSERT INTO private.crm_requests(title,created_by,process_id,version_id,stage_id)
 VALUES('WIP private active fixture',own,q.process_id,q.version_id,src),
 ('WIP private terminal fixture',own,q.process_id,q.version_id,target);
 SELECT total_count,nonterminal_count INTO new_total,new_live FROM private.crm_board_wip_occupancy(b1,c1);
 IF new_total<>old_total+2 OR new_live<>old_live+1 THEN RAISE EXCEPTION 'WIP aggregate occupancy'; END IF;
 IF EXISTS(SELECT 1 FROM private.crm_board_wip_entered_columns(src,target) x WHERE x.board_id IN (b1,b3)) THEN
  RAISE EXCEPTION 'WIP same column or inactive board counted'; END IF;
 IF NOT EXISTS(SELECT 1 FROM private.crm_board_wip_entered_columns(src,target) x WHERE x.board_id=b2 AND x.column_id=c3) THEN
  RAISE EXCEPTION 'WIP overlapping board entry omitted'; END IF;
 IF (SELECT count(*) FROM private.crm_board_wip_entered_columns(NULL,src) x WHERE x.board_id IN(b1,b2,b3))<>2 THEN
  RAISE EXCEPTION 'WIP initial entries'; END IF;
 IF EXISTS(SELECT 1 FROM private.crm_board_wip_entered_columns(src,src)) THEN RAISE EXCEPTION 'WIP no-op entry'; END IF;
 IF EXISTS(SELECT 1 FROM private.crm_board_wip_entered_columns(src,NULL)) THEN RAISE EXCEPTION 'WIP null destination'; END IF;
 IF EXISTS(SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
 WHERE n.nspname='private' AND p.proname IN ('crm_board_wip_occupancy','crm_board_wip_entered_columns')
 AND (p.prosecdef OR has_function_privilege('anon',p.oid,'EXECUTE')
 OR has_function_privilege('authenticated',p.oid,'EXECUTE') OR has_function_privilege('service_role',p.oid,'EXECUTE')))
 THEN RAISE EXCEPTION 'WIP internal helper ACL'; END IF;
END $test$;
SELECT 'WIP internal projection assertions passed' AS result;
