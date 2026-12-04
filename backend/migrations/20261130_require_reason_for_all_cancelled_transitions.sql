-- All CRM cancellations must include a user-entered reason.
-- The regular 'cancel' command already validates its reason; this closes the
-- status_override path that could previously move a card without any dialog.
-- Modify only these two guarded expressions in the installed function to
-- preserve all existing role, stage, and audit logic.
do $migration$
declare
  source_sql text;
  cancel_anchor constant text := 'if target_status=t.status then';
  old_review_gate constant text := '(t.status=''review'' and p_action=''change_status'')';
  new_review_gate constant text :=
    '(t.status=''review'' and p_action=''change_status'' and p_payload->>''status''<>''cancelled'')';
  check_prefix constant text :=
    'if target_status=''cancelled'' and nullif(btrim(p_payload->>''reason''),'''') is null then';
  replacement text;
begin
  select pg_get_functiondef(p.oid) into source_sql
  from pg_proc p join pg_namespace n on n.oid=p.pronamespace
  where n.nspname='public' and p.proname='task_transition'
  limit 1;

  if source_sql is null then
    raise exception 'task_transition function not found';
  end if;

  if strpos(source_sql,check_prefix)>0 then
    return; -- migration is idempotent
  end if;

  if (length(source_sql)-length(replace(source_sql,cancel_anchor,'')))
      <> length(cancel_anchor) then
    raise exception 'Unexpected task_transition cancellation anchor';
  end if;
  if (length(source_sql)-length(replace(source_sql,old_review_gate,'')))
      <> length(old_review_gate) then
    raise exception 'Unexpected task_transition stylist-review guard';
  end if;

  -- A cancellation is not an AI approval: require cancellation reason only.
  source_sql:=replace(source_sql,old_review_gate,new_review_gate);
  replacement:=
    'if target_status=''cancelled'' and nullif(btrim(p_payload->>''reason''),'''') is null then'
    ||chr(10)||'    raise exception ''Укажите причину отмены заявки'' using errcode=''22023'';'
    ||chr(10)||'  end if;'
    ||chr(10)||'  ';
  source_sql:=replace(source_sql,cancel_anchor,replacement||cancel_anchor);
  execute source_sql;
end
$migration$;
