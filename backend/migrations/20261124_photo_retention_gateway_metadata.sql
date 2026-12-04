-- Preserve the existing CRM function and permissions, but never expose the
-- maintenance claim token, lease, retry count or internal error to task viewers.
-- The file_purged_at field remains available to render historical placeholders.
do $sanitize$
declare fn text;
 old_expr text := 'to_jsonb(v)||jsonb_build_object(''author_name'',author.full_name)';
 new_expr text := '(to_jsonb(v) - ''file_purge_token'' - ''file_purge_claimed_at'' - ''file_purge_attempts'' - ''file_purge_error'')||jsonb_build_object(''author_name'',author.full_name)';
begin
 select pg_get_functiondef('public.local_gateway(text,text,jsonb)'::regprocedure)
 into fn;
 if strpos(fn,new_expr)>0 then
  null; -- Already applied.
 elsif strpos(fn,old_expr)>0 then
  execute replace(fn,old_expr,new_expr);
 else
  raise exception 'CRM version JSON projection changed; review sanitation before deploying';
 end if;
end $sanitize$;
