-- E5.4a: owner-only metadata audit feed. Never project previous/current JSON.
CREATE FUNCTION public.local_crm_admin_audit_list(p_token text,p_before_revision bigint DEFAULT NULL,p_limit integer DEFAULT 50)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_revision bigint; v_items jsonb; v_next text;
BEGIN
 SELECT revision INTO v_revision FROM private.e1_admin_state WHERE singleton;
 PERFORM private.e1_admin_guard(p_token,v_revision);
 IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100 OR (p_before_revision IS NOT NULL AND p_before_revision<1) THEN
  RAISE EXCEPTION 'Invalid audit pagination' USING errcode='22023';
 END IF;
 WITH page AS (
  SELECT a.revision,a.created_at,a.action,
    CASE WHEN a.action IN ('role.rename','role.create','e1.task_grant.set','org.unit.save','employee.role.set','employee.create','employee.active.set','process.draft.save','process.publish','transition.access.set','e1.membership.set','transition.rules.set','board.save','board.display.set','board.audience.set','board.shared_view.save','board.shared_view.archive','wip.rule.save','system.settings.save','system.module.set')
      AND a.subject ~ '^[A-Za-z0-9_.:-]{1,160}$' THEN a.subject ELSE NULL END AS subject
  FROM private.e1_admin_audit a
  WHERE a.revision<=v_revision AND (p_before_revision IS NULL OR a.revision<p_before_revision)
  ORDER BY a.revision DESC LIMIT p_limit+1
 ), visible AS (SELECT * FROM page ORDER BY revision DESC LIMIT p_limit)
 SELECT coalesce(jsonb_agg(jsonb_build_object('revision',revision::text,'created_at',created_at,'action',action,'subject',subject) ORDER BY revision DESC),'[]'::jsonb),
   CASE WHEN (SELECT count(*) FROM page)>p_limit THEN min(revision)::text ELSE NULL END
 INTO v_items,v_next FROM visible;
 RETURN jsonb_build_object('configuration_revision',v_revision::text,'items',v_items,'next_before_revision',v_next);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_admin_audit_list(text,bigint,integer) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_admin_audit_list(text,bigint,integer) TO service_role;
