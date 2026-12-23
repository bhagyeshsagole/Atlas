-- Authenticated, insert-only product feedback for Atlas.
-- Screenshots and health/profile data are intentionally excluded.

create table if not exists public.feedback (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  category text not null check (category in ('bug', 'feature_request', 'general', 'praise', 'other')),
  rating smallint not null check (rating between 1 and 5),
  message text not null check (char_length(btrim(message)) between 5 and 4000),
  app_version text not null check (char_length(app_version) <= 40),
  build_number text not null check (char_length(build_number) <= 40),
  os_version text not null check (char_length(os_version) <= 80),
  device_model text not null check (char_length(device_model) <= 80),
  created_at timestamptz not null default now(),
  status text not null default 'new' check (status in ('new', 'reviewing', 'resolved', 'archived'))
);

create index if not exists feedback_created_at_idx
  on public.feedback (created_at desc);
create index if not exists feedback_category_rating_idx
  on public.feedback (category, rating, created_at desc);

alter table public.feedback enable row level security;

drop policy if exists "feedback: authenticated insert own" on public.feedback;
create policy "feedback: authenticated insert own"
  on public.feedback
  for insert
  to authenticated
  with check (user_id = auth.uid());

revoke all on table public.feedback from anon, authenticated;
grant insert on table public.feedback to authenticated;

comment on table public.feedback is
  'Insert-only Atlas user feedback. Read and status changes use service-role/admin tooling.';

notify pgrst, 'reload schema';
