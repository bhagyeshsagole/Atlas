-- ============================================================
-- Atlas Core Schema
-- Migration: 20260329_001_atlas_core_schema
-- ============================================================

-- ────────────────────────────────────────────────────────────
-- EXTENSIONS
-- ────────────────────────────────────────────────────────────



-- ────────────────────────────────────────────────────────────
-- 1. USERS
-- ────────────────────────────────────────────────────────────
create table public.users (
    id                uuid        primary key references auth.users(id) on delete cascade,
    display_name      text        not null default '',
    height_cm         float       null,
    weight_kg         float       null,
    preferred_unit    text        not null default 'lb' check (preferred_unit in ('lb', 'kg')),
    created_at        timestamptz not null default now(),
    updated_at        timestamptz not null default now()
);

alter table public.users enable row level security;

create policy "users: select own" on public.users
    for select using (auth.uid() = id);

create policy "users: insert own" on public.users
    for insert with check (auth.uid() = id);

create policy "users: update own" on public.users
    for update using (auth.uid() = id);

create policy "users: delete own" on public.users
    for delete using (auth.uid() = id);


-- ────────────────────────────────────────────────────────────
-- 2. TRAINING BLUEPRINTS
-- ────────────────────────────────────────────────────────────
create table public.training_blueprints (
    id                  uuid        primary key default gen_random_uuid(),
    user_id             uuid        not null references public.users(id) on delete cascade,
    name                text        not null,
    weekly_lift_target  int         not null default 4,
    weekly_run_target   int         not null default 0,
    is_active           boolean     not null default true,
    created_at          timestamptz not null default now(),
    updated_at          timestamptz not null default now()
);

alter table public.training_blueprints enable row level security;

create policy "blueprints: select own" on public.training_blueprints
    for select using (auth.uid() = user_id);

create policy "blueprints: insert own" on public.training_blueprints
    for insert with check (auth.uid() = user_id);

create policy "blueprints: update own" on public.training_blueprints
    for update using (auth.uid() = user_id);

create policy "blueprints: delete own" on public.training_blueprints
    for delete using (auth.uid() = user_id);


-- ────────────────────────────────────────────────────────────
-- 3. BLUEPRINT DAYS
-- ────────────────────────────────────────────────────────────
create table public.blueprint_days (
    id              uuid    primary key default gen_random_uuid(),
    blueprint_id    uuid    not null references public.training_blueprints(id) on delete cascade,
    day_of_week     int     not null check (day_of_week between 0 and 6),
    workout_type    text    not null check (workout_type in (
                                'push','pull','legs',
                                'speed_run','long_run','easy_run','custom'
                            )),
    label           text    null
);

alter table public.blueprint_days enable row level security;

create policy "blueprint_days: select via blueprint" on public.blueprint_days
    for select using (
        exists (
            select 1 from public.training_blueprints b
            where b.id = blueprint_id and b.user_id = auth.uid()
        )
    );

create policy "blueprint_days: insert via blueprint" on public.blueprint_days
    for insert with check (
        exists (
            select 1 from public.training_blueprints b
            where b.id = blueprint_id and b.user_id = auth.uid()
        )
    );

create policy "blueprint_days: update via blueprint" on public.blueprint_days
    for update using (
        exists (
            select 1 from public.training_blueprints b
            where b.id = blueprint_id and b.user_id = auth.uid()
        )
    );

create policy "blueprint_days: delete via blueprint" on public.blueprint_days
    for delete using (
        exists (
            select 1 from public.training_blueprints b
            where b.id = blueprint_id and b.user_id = auth.uid()
        )
    );


-- ────────────────────────────────────────────────────────────
-- 4. WORKOUTS
-- ────────────────────────────────────────────────────────────
create table public.workouts (
    id                  uuid        primary key default gen_random_uuid(),
    user_id             uuid        not null references public.users(id) on delete cascade,
    workout_type        text        not null check (workout_type in ('lift','run','swim','other')),
    workout_subtype     text        null,
    title               text        null,
    started_at          timestamptz not null,
    ended_at            timestamptz null,
    duration_seconds    int         null,
    calories_burned     float       null,
    apple_health_id     text        null unique,
    notes               text        null,
    created_at          timestamptz not null default now(),
    updated_at          timestamptz not null default now()
);

alter table public.workouts enable row level security;

create policy "workouts: select own" on public.workouts
    for select using (auth.uid() = user_id);

create policy "workouts: insert own" on public.workouts
    for insert with check (auth.uid() = user_id);

create policy "workouts: update own" on public.workouts
    for update using (auth.uid() = user_id);

create policy "workouts: delete own" on public.workouts
    for delete using (auth.uid() = user_id);

create index idx_workouts_user_started on public.workouts(user_id, started_at desc);


-- ────────────────────────────────────────────────────────────
-- 5. EXERCISES (library)
-- ────────────────────────────────────────────────────────────
create table public.exercises (
    id              uuid        primary key default gen_random_uuid(),
    name            text        not null,
    muscle_group    text        not null check (muscle_group in (
                                    'chest','back','shoulders','biceps','triceps',
                                    'quads','hamstrings','glutes','calves','core','full_body'
                                )),
    category        text        not null check (category in (
                                    'compound','isolation','bodyweight','machine','cable'
                                )),
    is_default      boolean     not null default false,
    created_by      uuid        null references public.users(id) on delete set null,
    created_at      timestamptz not null default now()
);

alter table public.exercises enable row level security;

-- Everyone can read default exercises
create policy "exercises: select defaults" on public.exercises
    for select using (is_default = true);

-- Users can read their own custom exercises
create policy "exercises: select own custom" on public.exercises
    for select using (auth.uid() = created_by);

-- Users can create custom exercises
create policy "exercises: insert own" on public.exercises
    for insert with check (auth.uid() = created_by and is_default = false);

create policy "exercises: update own" on public.exercises
    for update using (auth.uid() = created_by and is_default = false);

create policy "exercises: delete own" on public.exercises
    for delete using (auth.uid() = created_by and is_default = false);


-- ────────────────────────────────────────────────────────────
-- 6. WORKOUT SETS
-- ────────────────────────────────────────────────────────────
create table public.workout_sets (
    id              uuid        primary key default gen_random_uuid(),
    workout_id      uuid        not null references public.workouts(id) on delete cascade,
    exercise_id     uuid        not null references public.exercises(id) on delete restrict,
    set_number      int         not null,
    weight_kg       float       null,
    weight_lb       float       null,
    reps            int         null,
    is_warmup       boolean     not null default false,
    rpe             float       null check (rpe is null or rpe between 1 and 10),
    created_at      timestamptz not null default now()
);

alter table public.workout_sets enable row level security;

create policy "workout_sets: select via workout" on public.workout_sets
    for select using (
        exists (
            select 1 from public.workouts w
            where w.id = workout_id and w.user_id = auth.uid()
        )
    );

create policy "workout_sets: insert via workout" on public.workout_sets
    for insert with check (
        exists (
            select 1 from public.workouts w
            where w.id = workout_id and w.user_id = auth.uid()
        )
    );

create policy "workout_sets: update via workout" on public.workout_sets
    for update using (
        exists (
            select 1 from public.workouts w
            where w.id = workout_id and w.user_id = auth.uid()
        )
    );

create policy "workout_sets: delete via workout" on public.workout_sets
    for delete using (
        exists (
            select 1 from public.workouts w
            where w.id = workout_id and w.user_id = auth.uid()
        )
    );

create index idx_workout_sets_workout on public.workout_sets(workout_id);


-- ────────────────────────────────────────────────────────────
-- 7. RUN DETAILS
-- ────────────────────────────────────────────────────────────
create table public.run_details (
    id                      uuid    primary key default gen_random_uuid(),
    workout_id              uuid    not null unique references public.workouts(id) on delete cascade,
    distance_km             float   not null,
    avg_pace_sec_per_km     int     null,
    avg_heart_rate          int     null,
    max_heart_rate          int     null,
    elevation_gain_m        float   null,
    splits_json             jsonb   null,
    route_data              jsonb   null
);

alter table public.run_details enable row level security;

create policy "run_details: select via workout" on public.run_details
    for select using (
        exists (
            select 1 from public.workouts w
            where w.id = workout_id and w.user_id = auth.uid()
        )
    );

create policy "run_details: insert via workout" on public.run_details
    for insert with check (
        exists (
            select 1 from public.workouts w
            where w.id = workout_id and w.user_id = auth.uid()
        )
    );

create policy "run_details: update via workout" on public.run_details
    for update using (
        exists (
            select 1 from public.workouts w
            where w.id = workout_id and w.user_id = auth.uid()
        )
    );

create policy "run_details: delete via workout" on public.run_details
    for delete using (
        exists (
            select 1 from public.workouts w
            where w.id = workout_id and w.user_id = auth.uid()
        )
    );


-- ────────────────────────────────────────────────────────────
-- 8. PR GOALS
-- ────────────────────────────────────────────────────────────
create table public.pr_goals (
    id                  uuid    primary key default gen_random_uuid(),
    user_id             uuid    not null references public.users(id) on delete cascade,
    exercise_id         uuid    not null references public.exercises(id) on delete cascade,
    target_weight_lb    float   not null,
    target_reps         int     not null default 1,
    starting_weight_lb  float   not null,
    started_at          date    not null,
    achieved_at         date    null,
    created_at          timestamptz not null default now()
);

alter table public.pr_goals enable row level security;

create policy "pr_goals: select own" on public.pr_goals
    for select using (auth.uid() = user_id);

create policy "pr_goals: insert own" on public.pr_goals
    for insert with check (auth.uid() = user_id);

create policy "pr_goals: update own" on public.pr_goals
    for update using (auth.uid() = user_id);

create policy "pr_goals: delete own" on public.pr_goals
    for delete using (auth.uid() = user_id);


-- ────────────────────────────────────────────────────────────
-- 9. HEALTH METRICS
-- ────────────────────────────────────────────────────────────
create table public.health_metrics (
    id                  uuid    primary key default gen_random_uuid(),
    user_id             uuid    not null references public.users(id) on delete cascade,
    date                date    not null,
    resting_heart_rate  float   null,
    hrv_ms              float   null,
    sleep_hours         float   null,
    sleep_quality       text    null check (sleep_quality is null or sleep_quality in ('good','fair','poor')),
    readiness_score     text    not null check (readiness_score in ('green','yellow','red')),
    steps               int     null,
    created_at          timestamptz not null default now(),
    unique (user_id, date)
);

alter table public.health_metrics enable row level security;

create policy "health_metrics: select own" on public.health_metrics
    for select using (auth.uid() = user_id);

create policy "health_metrics: insert own" on public.health_metrics
    for insert with check (auth.uid() = user_id);

create policy "health_metrics: update own" on public.health_metrics
    for update using (auth.uid() = user_id);

create policy "health_metrics: delete own" on public.health_metrics
    for delete using (auth.uid() = user_id);

create index idx_health_metrics_user_date on public.health_metrics(user_id, date desc);


-- ────────────────────────────────────────────────────────────
-- 10. AI INSIGHTS
-- ────────────────────────────────────────────────────────────
create table public.ai_insights (
    id              uuid        primary key default gen_random_uuid(),
    user_id         uuid        not null references public.users(id) on delete cascade,
    insight_type    text        not null check (insight_type in ('daily_mini','on_demand_weekly','on_demand_monthly')),
    content         text        not null,
    data_snapshot   jsonb       null,
    generated_at    timestamptz not null default now()
);

alter table public.ai_insights enable row level security;

create policy "ai_insights: select own" on public.ai_insights
    for select using (auth.uid() = user_id);

create policy "ai_insights: insert own" on public.ai_insights
    for insert with check (auth.uid() = user_id);

create policy "ai_insights: delete own" on public.ai_insights
    for delete using (auth.uid() = user_id);

create index idx_ai_insights_user_generated on public.ai_insights(user_id, generated_at desc);


-- ────────────────────────────────────────────────────────────
-- 11. WORKOUT TEMPLATES
-- ────────────────────────────────────────────────────────────
create table public.workout_templates (
    id                  uuid        primary key default gen_random_uuid(),
    user_id             uuid        not null references public.users(id) on delete cascade,
    name                text        not null,
    workout_type        text        not null check (workout_type in ('lift','run','swim','other')),
    workout_subtype     text        null,
    created_at          timestamptz not null default now(),
    updated_at          timestamptz not null default now()
);

alter table public.workout_templates enable row level security;

create policy "workout_templates: select own" on public.workout_templates
    for select using (auth.uid() = user_id);

create policy "workout_templates: insert own" on public.workout_templates
    for insert with check (auth.uid() = user_id);

create policy "workout_templates: update own" on public.workout_templates
    for update using (auth.uid() = user_id);

create policy "workout_templates: delete own" on public.workout_templates
    for delete using (auth.uid() = user_id);


-- ────────────────────────────────────────────────────────────
-- 12. TEMPLATE EXERCISES
-- ────────────────────────────────────────────────────────────
create table public.template_exercises (
    id              uuid    primary key default gen_random_uuid(),
    template_id     uuid    not null references public.workout_templates(id) on delete cascade,
    exercise_id     uuid    not null references public.exercises(id) on delete cascade,
    display_order   int     not null,
    default_sets    int     not null default 3
);

alter table public.template_exercises enable row level security;

create policy "template_exercises: select via template" on public.template_exercises
    for select using (
        exists (
            select 1 from public.workout_templates t
            where t.id = template_id and t.user_id = auth.uid()
        )
    );

create policy "template_exercises: insert via template" on public.template_exercises
    for insert with check (
        exists (
            select 1 from public.workout_templates t
            where t.id = template_id and t.user_id = auth.uid()
        )
    );

create policy "template_exercises: update via template" on public.template_exercises
    for update using (
        exists (
            select 1 from public.workout_templates t
            where t.id = template_id and t.user_id = auth.uid()
        )
    );

create policy "template_exercises: delete via template" on public.template_exercises
    for delete using (
        exists (
            select 1 from public.workout_templates t
            where t.id = template_id and t.user_id = auth.uid()
        )
    );


-- ────────────────────────────────────────────────────────────
-- AUTO-UPDATE updated_at TRIGGER
-- ────────────────────────────────────────────────────────────
create or replace function public.set_updated_at()
returns trigger language plpgsql as $$
begin
    new.updated_at = now();
    return new;
end;
$$;

create trigger trg_users_updated_at
    before update on public.users
    for each row execute function public.set_updated_at();

create trigger trg_blueprints_updated_at
    before update on public.training_blueprints
    for each row execute function public.set_updated_at();

create trigger trg_workouts_updated_at
    before update on public.workouts
    for each row execute function public.set_updated_at();

create trigger trg_templates_updated_at
    before update on public.workout_templates
    for each row execute function public.set_updated_at();


-- ────────────────────────────────────────────────────────────
-- AUTO-CREATE USER ROW ON SIGN-UP
-- ────────────────────────────────────────────────────────────
create or replace function public.handle_new_user()
returns trigger language plpgsql security definer as $$
begin
    insert into public.users (id, display_name)
    values (
        new.id,
        coalesce(new.raw_user_meta_data->>'display_name', '')
    )
    on conflict (id) do nothing;
    return new;
end;
$$;

create trigger trg_on_auth_user_created
    after insert on auth.users
    for each row execute function public.handle_new_user();
