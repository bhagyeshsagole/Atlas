-- Privacy-minimized, insert-only nonfatal diagnostics for Atlas.
-- Actual iOS crashes continue to use Apple's TestFlight/Xcode crash reports.

create table if not exists public.error_events (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  user_hash text not null check (char_length(user_hash) = 24),
  occurred_at timestamptz not null default now(),
  received_at timestamptz not null default now(),
  app_version text not null check (char_length(app_version) <= 40),
  build_number text not null check (char_length(build_number) <= 40),
  environment text not null default 'production' check (environment in ('production', 'beta')),
  error_type text not null check (char_length(error_type) between 1 and 160),
  error_domain text not null check (char_length(error_domain) between 1 and 160),
  error_code integer not null,
  feature text not null check (char_length(feature) between 1 and 64),
  operation text not null check (char_length(operation) between 1 and 96),
  tags jsonb not null default '{}'::jsonb,
  fingerprint jsonb not null default '[]'::jsonb,
  breadcrumbs jsonb not null default '[]'::jsonb
);

create index if not exists error_events_received_at_idx
  on public.error_events (received_at desc);
create index if not exists error_events_feature_operation_idx
  on public.error_events (feature, operation, received_at desc);

alter table public.error_events enable row level security;

drop policy if exists "error_events: authenticated insert own" on public.error_events;
create policy "error_events: authenticated insert own"
  on public.error_events
  for insert
  to authenticated
  with check (user_id = auth.uid());

revoke all on table public.error_events from anon, authenticated;
grant insert on table public.error_events to authenticated;

comment on table public.error_events is
  'Insert-only, privacy-minimized Atlas nonfatal diagnostics. Read with service-role/admin tooling only.';

notify pgrst, 'reload schema';
