-- Owner-bound employee-to-Canvas directory. Uses the same effective visibility
-- predicate as the request workspace; no permissions are granted by this read.
CREATE FUNCTION public.local_crm_employee_board_access(p_token text,p_user uuid,p_limit integer,p_offset integer)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_actor uuid; v_revision bigint; v_items jsonb; v_next integer; v_role text; v_active boolean;
BEGIN
 SELECT revision INTO v_revision FROM private.e1_admin_state WHERE singleton;
 v_actor:=private.e1_admin_guard(p_token,v_revision);
 IF NOT private.crm_acl_owner(v_actor) THEN RAISE EXCEPTION 'Owner authorization required' USING errcode='42501'; END IF;
 SELECT role INTO v_role FROM public.profiles WHERE id=p_user;
 IF NOT FOUND OR p_user=v_actor OR v_role='superuser' THEN RAISE EXCEPTION 'Protected or unknown employee' USING errcode='42501'; END IF;
 IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 50 OR p_offset IS NULL OR p_offset NOT BETWEEN 0 AND 1000000
 THEN RAISE EXCEPTION 'Invalid pagination' USING errcode='22023'; END IF;
 v_active:=private.crm_acl_actor_active(p_user);
 WITH page AS (
  SELECT b.id,b.name,b.active,m.id member_id,m.active member_active,t.name template_name,t.active template_active,
   private.crm_acl_board_visible_for_user(b.id,p_user) effective_visible
  FROM private.crm_boards b
  LEFT JOIN private.crm_board_acl_profiles m ON m.board_id=b.id AND m.kind='member' AND m.employee_id=p_user
  LEFT JOIN private.crm_board_acl_profiles t ON t.board_id=b.id AND t.id=m.template_id AND t.kind='template'
  ORDER BY b.name,b.id LIMIT p_limit+1 OFFSET p_offset
 ), numbered AS (SELECT page.*,row_number() OVER (ORDER BY name,id) rn FROM page)
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',id,'name',name,'active',active,'member_id',member_id,
 'member_active',member_active,'template_name',template_name,'template_active',template_active,
 'effective_visible',effective_visible) ORDER BY rn) FILTER (WHERE rn<=p_limit),'[]'::jsonb),
 CASE WHEN count(*)>p_limit THEN p_offset+p_limit ELSE NULL END INTO v_items,v_next FROM numbered;
 RETURN jsonb_build_object('configuration_revision',v_revision::text,'actor_active',v_active,'items',v_items,'next_offset',v_next);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_employee_board_access(text,uuid,integer,integer) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_employee_board_access(text,uuid,integer,integer) TO service_role;
