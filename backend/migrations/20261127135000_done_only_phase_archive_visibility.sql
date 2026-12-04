-- Restrict frozen department archives to personal "Done" columns.
-- Shared manager aggregate columns intentionally show only currently active tasks.
-- Uses the existing production function as the base to preserve other gateway fixes.
-- This guarded patch refuses to run unless both archive authorization branches
-- still contain the known legacy aggregate-column permission.
do $migration$
declare
  existing_definition text;
  updated_definition text;
  permission_pattern text := $pattern$\s+or \(case r\.phase\s+when 'styling' then 'manager\.styling'\s+when 'creator' then 'manager\.creator'\s+when 'design' then 'manager\.design'\s+else 'manager\.testing' end\)=any\(role\.workflow_columns\)$pattern$;
  match_count integer;
begin
  select pg_get_functiondef('public.local_gateway(text,text,jsonb)'::regprocedure)
    into existing_definition;
  select count(*) into match_count
    from regexp_matches(existing_definition,permission_pattern,'g');
  -- Safe to re-run after Supabase MCP has already applied the migration.
  -- Still fail closed if an unfamiliar gateway definition is encountered.
  if match_count = 0 then
    if (select count(*) from regexp_matches(existing_definition,
      $done_pattern$else 'testing.done' end\)=any\(role\.workflow_columns\)$done_pattern$,'g')) = 2 then
      return;
    end if;
    raise exception 'Unexpected phase archive authorization structure: no aggregate grants and missing Done checks';
  end if;
  if match_count <> 2 then
    raise exception 'Unexpected phase archive authorization structure: expected 2 aggregate grants, found %',match_count;
  end if;
  updated_definition := regexp_replace(existing_definition,permission_pattern,'','g');
  execute updated_definition;
end $migration$;
