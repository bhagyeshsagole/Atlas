"""Applies the migrations that aren't live yet to a saved copy of the live schema, twice, and runs the SQL tests on it.

    tools/astra/rehearse.py SCHEMA.sql [FIRST]

SCHEMA.sql comes from `pg_dump --schema-only --schema=public`. FIRST is the version of the first migration to apply,
20261221000000 without it. Everything happens in a throwaway cluster on ports of its own. Nothing reaches a server.
"""
from pathlib import Path
import re
import sys

import localdb as local
import query_tests

local.DB, local.REST, local.API = 55200, 55201, 55202
# The parts of a Supabase project outside the public schema that localdb.sql doesn't have.
OUTSIDE = """
do $$ begin create role supabase_admin; exception when duplicate_object then null; end $$;
create schema storage;
grant usage on schema storage to anon, authenticated, service_role;
create table storage.buckets (id text primary key, name text, public boolean, file_size_limit bigint, allowed_mime_types text[]);
create table storage.objects (id uuid primary key default gen_random_uuid(), bucket_id text, name text, owner uuid);
alter table storage.objects enable row level security;
create function storage.foldername(name text) returns text[] language sql immutable as $$ select string_to_array(name, '/') $$;
"""
# A dump of the public schema leaves these out.
AFTER = """
create trigger trg_on_auth_user_created after insert on auth.users for each row execute function public.handle_new_user();
alter publication supabase_realtime add table public.friendships, public.food_logs, public.workouts;
"""
# Consent went first, because it closed a hole.
FIRST = "20261222010000"


class Copy(local.Database):
    def migrate(self):
        self.apply(local.ROOT/"tools/astra/localdb.sql")
        self.apply(Path("outside"), OUTSIDE)
        dump = re.sub(r"^\\(un)?restrict.*$", "", Path(sys.argv[1]).read_text(), flags=re.M)
        self.apply(Path(sys.argv[1]), dump.replace("CREATE SCHEMA public;", ""))
        self.apply(Path("after"), AFTER)
        start = sys.argv[2] if len(sys.argv) > 2 else "20261221000000"
        files = [file for file in sorted((local.ROOT/"supabase/migrations").glob("*.sql")) if file.name >= start]
        files.sort(key=lambda file: not file.name.startswith(FIRST))
        for _ in range(2):
            for file in files:
                self.apply(file)
        print(f"{len(files)} migrations applied twice to the saved schema")


if __name__ == "__main__":
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    with Copy():
        local.check()
        print("Functions with full rights that anyone can run:", local.value(
            "select coalesce(string_agg(p.proname, ', '), 'none') from pg_proc p where p.pronamespace = 'public'::regnamespace "
            "and p.prosecdef and p.prorettype <> 'trigger'::regtype and has_function_privilege('anon', p.oid, 'execute')"))
        print("Tables without row security:", local.value(
            "select coalesce(string_agg(relname, ', '), 'none') from pg_class where relnamespace = 'public'::regnamespace and relkind = 'r' and not relrowsecurity"))
    local.Database = Copy
    sys.exit(query_tests.main(live=True))
