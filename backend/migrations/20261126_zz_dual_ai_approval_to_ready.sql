-- AI images approved by BOTH the assigned stylist and management now go
-- to Ready, independently of the category route. The manager's existing,
-- audited bypass remains available if the stylist has not confirmed this cycle.
-- In design categories a designer can then claim a Ready task; the claim
-- atomically advances the status to Design without granting a status override.
-- No existing task data is mutated by this migration.
do $dual_ai_ready$
declare
  definition text;
  old_approval text := $old_approval$update public.tasks set ai_approved_at=now(),status=case when c.route='design' then 'design' else 'ready' end,stylist_bypass_reason=reason where id=t.id;$old_approval$;
  new_approval text := $new_approval$update public.tasks set ai_approved_at=now(),
    status=case when t.stylist_reviewed_cycle=t.current_cycle then 'ready'
                when c.route='design' then 'design' else 'ready' end,
    stylist_bypass_reason=reason where id=t.id;$new_approval$;
  old_claim_guard text := $old_claim_guard$or t.status not in ('design','design_rework') or t.designer_id is not null then$old_claim_guard$;
  new_claim_guard text := $new_claim_guard$or (t.status not in ('design','design_rework') and not
        (t.status='ready' and exists(
          select 1 from public.categories
          where id=t.category_id and route='design'
        ))) or t.designer_id is not null then$new_claim_guard$;
  old_claim_update text := $old_claim_update$update public.tasks set designer_id=uid where id=t.id;$old_claim_update$;
  new_claim_update text := $new_claim_update$update public.tasks set designer_id=uid,
    status=case when t.status='ready' then 'design' else t.status end where id=t.id;$new_claim_update$;
begin
  select pg_get_functiondef('public.task_transition(text,uuid,text,jsonb)'::regprocedure)
    into definition;
  if position(new_approval in definition)>0 and
     position(new_claim_guard in definition)>0 and
     position(new_claim_update in definition)>0 then
    return;
  end if;
  if position(old_approval in definition)=0 or
     position(old_claim_guard in definition)=0 or
     position(old_claim_update in definition)=0 then
    raise exception 'task_transition was modified: review the AI approval and design claim branches before applying';
  end if;
  definition := replace(definition,old_approval,new_approval);
  definition := replace(definition,old_claim_guard,new_claim_guard);
  definition := replace(definition,old_claim_update,new_claim_update);
  execute definition;
end $dual_ai_ready$;
