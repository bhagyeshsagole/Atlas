-- Local catalog assertions only. No application rows or schema changes.
\set ON_ERROR_STOP on
begin read only;
do $$
declare
  missing text;
begin
  with expected(relation, field) as (values
      ('public.workout_sets', 'exercise_id'),
      ('public.template_exercises', 'exercise_id'),
      ('public.template_exercises', 'template_id'),
      ('public.template_group_items', 'template_id')
  )
  select string_agg(relation || '.' || field, ', ') into missing
  from expected e where not exists (
    select from pg_index idx
    join pg_attribute col on col.attrelid = idx.indrelid and col.attnum = idx.indkey[0]
    join pg_class c on c.oid = idx.indexrelid
    join pg_am am on am.oid = c.relam
    where idx.indrelid = e.relation::regclass and col.attname = e.field
      and idx.indpred is null and idx.indisvalid and idx.indisready and am.amname = 'btree'
  );
  if missing is not null then raise exception 'Missing leading indexes for %', missing; end if;
end $$;
explain (costs on) select template_id, count(*) from public.template_exercises
where template_id = '00000000-0000-4000-8000-000000000001' group by template_id;
rollback;
