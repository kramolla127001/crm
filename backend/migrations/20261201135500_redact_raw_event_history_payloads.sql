-- The legacy /events read endpoint was returning full before/after
-- task JSON. Even after stage filtering that could expose adjacent stages'
-- private fields through a transition. Preserve event IDs/actions while
-- returning only presentation-safe, stage-scoped details.
DO $guard$
DECLARE def text; start_at integer; end_at integer; section_text text;
BEGIN
 SELECT pg_get_functiondef('public.local_gateway(text,text,jsonb)'::regprocedure) INTO def;
 start_at:=strpos(def,E' elsif p_op=''events'' then');
 end_at:=strpos(def,E' elsif p_op=''rejections'' then');
 IF start_at=0 OR end_at<=start_at THEN
  RAISE EXCEPTION 'Unexpected event endpoint boundaries';
 END IF;
 section_text:=substr(def,start_at,end_at-start_at);
 IF strpos(section_text,'''details'',e.details #- ''{payload,ctr_best}'' #- ''{payload,ctr_worst}''')=0 THEN
  RAISE EXCEPTION 'Unexpected legacy events projection';
 END IF;
 section_text:=replace(section_text,
  '''details'',e.details #- ''{payload,ctr_best}'' #- ''{payload,ctr_worst}''',
  $safe$'details',jsonb_strip_nulls(jsonb_build_object(
    'before',jsonb_build_object('status',e.details #>> '{before,status}'),
    'after',jsonb_build_object('status',e.details #>> '{after,status}'),
    'payload',jsonb_build_object('reason',e.details #> '{payload,reason}'),
    'kind',e.details->>'kind',
    'version',e.details->'version',
    'mode',e.details->>'mode'
   ))$safe$);
 def:=substr(def,1,start_at-1)||section_text||substr(def,end_at);
 EXECUTE def;
END $guard$;
