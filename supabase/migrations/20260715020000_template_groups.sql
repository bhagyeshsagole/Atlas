create table if not exists public.template_groups (
    id uuid primary key default gen_random_uuid(),
    user_id uuid not null references public.users(id) on delete cascade,
    name text not null check (char_length(trim(name)) between 1 and 60),
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now()
);

create table if not exists public.template_group_items (
    group_id uuid not null references public.template_groups(id) on delete cascade,
    template_id uuid not null references public.workout_templates(id) on delete cascade,
    sort_order integer not null default 0,
    created_at timestamptz not null default now(),
    primary key (group_id, template_id)
);

alter table public.template_groups enable row level security;
alter table public.template_group_items enable row level security;

drop policy if exists "Users manage own template groups" on public.template_groups;
create policy "Users manage own template groups"
on public.template_groups for all
using (lower(user_id::text) = lower(auth.uid()::text))
with check (lower(user_id::text) = lower(auth.uid()::text));

drop policy if exists "Users manage own template group items" on public.template_group_items;
create policy "Users manage own template group items"
on public.template_group_items for all
using (
    exists (
        select 1 from public.template_groups g
        where g.id = group_id
          and lower(g.user_id::text) = lower(auth.uid()::text)
    )
)
with check (
    exists (
        select 1 from public.template_groups g
        where g.id = group_id
          and lower(g.user_id::text) = lower(auth.uid()::text)
    )
);

create index if not exists template_groups_user_id_idx
on public.template_groups(user_id, created_at);

create index if not exists template_group_items_sort_idx
on public.template_group_items(group_id, sort_order);
