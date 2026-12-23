"""Offline expectations and SQL source checks. This does not execute PostgreSQL."""
from itertools import product
from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parents[2]
MIGRATIONS = ROOT / "supabase/migrations"


def sql(suffix):
    text = next(MIGRATIONS.glob("*_" + suffix + ".sql")).read_text()
    return " ".join(re.sub(r"--[^\n]*", "", text).lower().split())


def shared_fields(authenticated, accepted, viewer_consent, owner_consent, viewer, owner):
    if not (authenticated and accepted and viewer_consent and owner_consent):
        return set()
    return set(viewer).intersection(owner, {"workouts", "meals", "sleep"})


class ConsentTests(unittest.TestCase):
    def test_matrix(self):
        toggles = ("sleep", "workouts", "meals")
        for conditions in product([False, True], repeat=4):
            for left, right in product(range(8), repeat=2):
                a = {name for bit, name in enumerate(toggles) if left & (1 << bit)}
                b = {name for bit, name in enumerate(toggles) if right & (1 << bit)}
                result = shared_fields(*conditions, a | {"hrv"}, b | {"hrv"})
                expected = (left & right) if all(conditions) else 0
                self.assertEqual({v for i, v in enumerate(toggles) if expected & 1 << i}, result)

    def test_mutual_consent_source(self):
        policy = sql("mutual_social_widget_sharing")
        mutual = policy.split("function public.mutually_shares(", 1)[1].split("$$;", 1)[0]
        self.assertIn("viewer.sharing_consent_at is not null and owner.sharing_consent_at is not null", mutual)
        self.assertIn("viewer.id = auth.uid()", mutual)
        self.assertIn("else false", mutual)
        for category in ("sleep", "workouts", "meals"):
            self.assertIn(f"when '{category}' then viewer.share_{category} and owner.share_{category}", mutual)
        self.assertEqual(policy.count("public.are_friends(auth.uid(),"), 4)
        for table in ("workouts", "workout_sets", "run_details", "food_logs"):
            section = policy.split('create policy "' + table + ': friends read"', 1)[1].split(";", 1)[0]
            self.assertIn("public.are_friends(auth.uid()", section)
            self.assertIn("and public.mutually_shares(", section)

    def test_private_health_projection(self):
        policy = sql("mutual_social_widget_sharing")
        self.assertIn('drop policy if exists "health_metrics: friends read"', policy)
        feed = policy.split("function public.friend_social_widget_feed(", 1)[1]
        self.assertIn("status = 'accepted'", feed)
        self.assertIn("public.mutually_shares(hm.user_id, 'sleep')", feed)
        self.assertNotRegex(feed, r"hrv_ms|resting_heart_rate|apns_token|hm\.\*")
        self.assertIn("limit least(greatest(coalesce(limit_count, 12), 1), 30)", feed)
        self.assertIn("revoke all on function public.friend_social_widget_feed(integer) from public", feed)

    def test_insert_only(self):
        for table in ("feedback", "error_events"):
            body = sql(table)
            self.assertIn(f"alter table public.{table} enable row level security", body)
            self.assertIn("for insert to authenticated with check (user_id = auth.uid())", body)
            self.assertIn(f"revoke all on table public.{table} from anon, authenticated", body)
            self.assertIn(f"grant insert on table public.{table} to authenticated", body)

    def test_names_and_settings(self):
        self.assertIn("auth.role() = 'authenticated'", sql("usernames_authenticated_read"))
        self.assertIn("using (user_id = auth.uid()) with check (user_id = auth.uid())",
                      sql("friend_notification_preferences"))

    def test_edge_auth_contract(self):
        config = (ROOT / "supabase/config.toml").read_text()
        for name in ("delete-account", "claude-proxy"):
            self.assertRegex(config, r"\[functions\." + name + r"\]\s+verify_jwt\s*=\s*true")
        # The webhook has its own secret and no user token. tools/astra/edge_tests runs the function itself.
        self.assertRegex(config, r"\[functions\.notify-friend-activity\]\s+verify_jwt\s*=\s*false")
        sender = (ROOT / "supabase/functions/notify-friend-activity/handler.ts").read_text()
        self.assertLess(sender.index("Unauthorized"), sender.index("const admin = createClient"))
        self.assertIn('eq("status", "accepted")', sender)
        self.assertIn("row.sharing_consent_at != null", sender)
        self.assertIn("preference?.muted !== true", sender)

    def test_friend_sleep(self):
        body = sql("friend_sleep")
        self.assertIn("returns table (date date, sleep_hours double precision)", body)
        self.assertIn("public.are_friends(auth.uid(), target)", body)
        self.assertIn("public.mutually_shares(target, 'sleep')", body)
        self.assertNotRegex(body, r"hrv_ms|resting_heart_rate|hm\.\*")
        self.assertIn("revoke all on function public.friend_sleep(uuid) from public, anon", body)


if __name__ == "__main__":
    unittest.main(verbosity=2)
