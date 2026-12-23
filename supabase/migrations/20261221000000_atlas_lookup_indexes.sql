-- Local proposal. Check the live-equivalent schema and representative plans in a
-- disposable database before release review. Reuse valid leading btree keys.
do $$
declare
  target record;
  table_oid regclass;
  attribute smallint;
begin
  for target in select * from (values
    ('workout_sets', 'exercise_id'),
    ('template_exercises', 'exercise_id'),
    ('template_exercises', 'template_id'),
    ('template_group_items', 'template_id')
  ) as candidates(table_name, column_name)
  loop
    table_oid := format('public.%I', target.table_name)::regclass;
    select attnum into strict attribute from pg_catalog.pg_attribute
      where attrelid = table_oid and attname = target.column_name and not attisdropped;
    if not exists (
      select 1 from pg_catalog.pg_index i
      join pg_catalog.pg_class c on c.oid = i.indexrelid
      join pg_catalog.pg_am a on a.oid = c.relam
      where i.indrelid = table_oid and i.indisvalid and i.indisready
        and i.indpred is null and i.indkey[0] = attribute and a.amname = 'btree'
    ) then
      execute format('create index %I on public.%I (%I)',
        'atlas_' || target.table_name || '_' || target.column_name || '_idx',
        target.table_name, target.column_name);
    end if;
  end loop;
end $$;
