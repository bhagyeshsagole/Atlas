-- Add preferred_distance_unit column to users table.
-- Defaults to 'km'. Accepted values: 'km' | 'mi'.

alter table public.users
    add column if not exists preferred_distance_unit text not null default 'km';
