-- E3.6 preliminary, internal-only projection helpers.
-- No limit settings, triggers, mutation hooks or public endpoints.
-- Counts are sensitive internal data: never expose them via service_role RPC.
CREATE FUNCTION private.crm_board_wip_occupancy(p_board uuid,p_column uuid)
RETURNS TABLE(total_count bigint,nonterminal_count bigint)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $f$
 SELECT count(*),count(*) FILTER (WHERE NOT s.is_terminal)
 FROM private.crm_board_stage_map m
 JOIN private.crm_requests r ON r.stage_id=m.stage_id
 JOIN private.crm_process_stages s ON s.id=r.stage_id AND s.version_id=r.version_id
 WHERE m.board_id=p_board AND m.column_id=p_column
$f$;
REVOKE ALL ON FUNCTION private.crm_board_wip_occupancy(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;

-- A new request has NULL source. Moving between two stages in one mapped
-- column does not enter it again. Each active board is evaluated independently.
-- This is geometry, not an authorization or capacity decision.
CREATE FUNCTION private.crm_board_wip_entered_columns(p_from_stage uuid,p_to_stage uuid)
RETURNS TABLE(board_id uuid,column_id uuid)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $f$
 SELECT m.board_id,m.column_id
 FROM private.crm_board_stage_map m
 JOIN private.crm_boards b ON b.id=m.board_id AND b.active
 WHERE m.stage_id=p_to_stage AND NOT EXISTS(
  SELECT 1 FROM private.crm_board_stage_map prev
  WHERE prev.board_id=m.board_id AND prev.column_id=m.column_id
   AND prev.stage_id=p_from_stage
 )
 ORDER BY m.board_id,m.column_id
$f$;
REVOKE ALL ON FUNCTION private.crm_board_wip_entered_columns(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
