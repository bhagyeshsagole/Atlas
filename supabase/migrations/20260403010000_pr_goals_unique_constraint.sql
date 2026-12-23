-- Add unique constraint on (user_id, exercise_id) so upsert(onConflict:) works correctly.
-- Without this, upsert falls back to insert and creates duplicate rows instead of updating.

-- First remove duplicate rows, keeping only the most recently updated one per (user_id, exercise_id).
delete from public.pr_goals
where id not in (
    select distinct on (user_id, exercise_id) id
    from public.pr_goals
    order by user_id, exercise_id, id desc
);

do $$
begin
    if not exists (
        select 1
        from pg_constraint
        where conname = 'unique_user_exercise_goal'
    ) then
        alter table public.pr_goals
            add constraint unique_user_exercise_goal unique (user_id, exercise_id);
    end if;
end $$;
