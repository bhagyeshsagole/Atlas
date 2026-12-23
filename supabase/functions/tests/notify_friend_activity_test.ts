import { assertEquals, assertFalse } from "jsr:@std/assert@1.0.13";
import { exportPKCS8, generateKeyPair } from "npm:jose@5.9.6";
import { handle } from "../notify-friend-activity/handler.ts";
import { ATHLETE, type Call, FRIEND, OTHER, post, reply, withServer } from "./stub.ts";

const { privateKey } = await generateKeyPair("ES256", { extractable: true });
for (const [name, value] of Object.entries({
  SUPABASE_URL: "http://project.invalid", SUPABASE_SERVICE_ROLE_KEY: "service", FRIEND_ACTIVITY_WEBHOOK_SECRET: "secret",
  APNS_KEY_ID: "KEY", APNS_TEAM_ID: "TEAM", APNS_BUNDLE_ID: "app.atlas", APNS_SIGNING_KEY: (await exportPKCS8(privateKey)).replaceAll("\n", "\\n"),
})) Deno.env.set(name, value);

const WORKOUT = "44444444-4444-4444-8444-444444444444";
const ago = (minutes: number) => new Date(Date.now() - minutes * 60_000).toISOString();
const consent = { sharing_consent_at: "2026-01-01T00:00:00Z", share_workouts: true, share_meals: true };

type World = {
  friendships?: unknown; users?: unknown; workouts?: unknown; meals?: unknown; profiles?: unknown; preferences?: unknown; usernames?: unknown; apns?: Response;
};

function world(change: World = {}) {
  const table = (value: unknown) => value instanceof Response ? value : reply(value);
  return {
    "GET /rest/v1/friendships": table(change.friendships ?? [{ from_user: FRIEND, to_user: ATHLETE }]),
    "GET /rest/v1/users": table(change.users ?? [{ id: ATHLETE, display_name: "Sam", ...consent }, { id: FRIEND, ...consent }]),
    "GET /rest/v1/workouts": table(change.workouts ?? [{ id: WORKOUT, created_at: ago(0), ended_at: ago(1), started_at: ago(60) }]),
    "GET /rest/v1/food_logs": table(change.meals ?? [{ id: WORKOUT, created_at: ago(0), logged_at: ago(1) }]),
    "GET /rest/v1/profiles": table(change.profiles ?? [{ id: FRIEND, apns_token: "phone", notify_friend_workouts: true, notify_friend_meals: true }]),
    "GET /rest/v1/friend_notification_preferences": table(change.preferences ?? []),
    "GET /rest/v1/usernames": table(change.usernames ?? []),
    "PATCH /rest/v1/profiles": reply(null, 204),
    "POST /3/device/": change.apns ?? reply(null, 200),
  };
}

const activity = { userId: ATHLETE, activityType: "workout", summary: { id: WORKOUT, workoutType: "lift", title: "Push", durationSeconds: 5400 } };
const meal = { userId: ATHLETE, activityType: "meal", summary: { id: WORKOUT, mealType: "lunch", calories: 650, proteinG: 45.4 } };
const call = (body: unknown = activity) => handle(post(body, { "x-webhook-secret": "secret" }));
const pushes = (calls: Call[]) => calls.filter(({ url }) => url.host === "api.push.apple.com");

async function notified(change: World, body: unknown = activity): Promise<number> {
  let count = -1;
  await withServer(world(change), async (calls) => {
    const response = await call(body);
    count = pushes(calls).length;
    if (response.ok) assertEquals((await response.json()).notified, count);
  });
  return count;
}

Deno.test("F-562 a workout alert opens the workout and replaces the app's own alert", async () => {
  await withServer(world(), async (calls) => {
    assertEquals(await (await call()).json(), { ok: true, notified: 1 });
    const [push] = pushes(calls);
    assertEquals(push.url.pathname, "/3/device/phone");
    assertEquals(push.headers.get("apns-collapse-id"), `friend-workout-${WORKOUT}`);
    assertEquals(push.headers.get("apns-topic"), "app.atlas");
    assertEquals(push.json(), {
      aps: { alert: { title: "Sam just finished a workout", body: "Push, 1h 30m" }, sound: "default", category: "friend-workout" },
      type: "friend_workout", friendId: ATHLETE, workoutId: WORKOUT,
    });
  });
});

Deno.test("F-562 a meal alert has its own identifier and category", async () => {
  await withServer(world(), async (calls) => {
    await call(meal);
    const [push] = pushes(calls);
    assertEquals(push.headers.get("apns-collapse-id"), `friend-meal-batch-${ATHLETE}`);
    assertEquals((push.json().aps as Record<string, unknown>).category, "friend-meal");
    assertEquals((push.json().aps as { alert: { body: string } }).alert.body, "650 cal, 45g protein");
  });
});

Deno.test("F-562 friends see a username, and never an email address", async () => {
  const email = [{ id: ATHLETE, display_name: "sam@example.com", ...consent }, { id: FRIEND, ...consent }];
  for (const [change, title] of [
    [{ users: email }, "A friend just finished a workout"],
    [{ users: email, usernames: [{ username: "sam" }] }, "@sam just finished a workout"],
  ] as [World, string][]) {
    await withServer(world(change), async (calls) => {
      await call();
      assertEquals((pushes(calls)[0].json().aps as { alert: { title: string } }).alert.title, title);
      assertFalse(pushes(calls)[0].body.includes("example.com"));
    });
  }
});

Deno.test("F-562 nobody is told without consent from both people", async () => {
  const none = { sharing_consent_at: null, share_workouts: true, share_meals: true };
  assertEquals(await notified({ friendships: [] }), 0);
  assertEquals(await notified({ users: [{ id: ATHLETE, ...consent }, { id: FRIEND, ...none }] }), 0);
  assertEquals(await notified({ users: [{ id: ATHLETE, ...none }, { id: FRIEND, ...consent }] }), 0);
  assertEquals(await notified({ users: [{ id: ATHLETE, ...consent }, { id: FRIEND, ...consent, share_workouts: false }] }), 0);
  assertEquals(await notified({ users: [{ id: ATHLETE, ...consent }, { id: FRIEND, ...consent, share_workouts: false }] }, meal), 1);
});

Deno.test("F-562 global and per-friend settings are respected", async () => {
  assertEquals(await notified({ profiles: [{ id: FRIEND, apns_token: null, notify_friend_workouts: true }] }), 0);
  assertEquals(await notified({ profiles: [{ id: FRIEND, apns_token: "phone", notify_friend_workouts: false }] }), 0);
  assertEquals(await notified({ preferences: [{ user_id: FRIEND, muted: true }] }), 0);
  assertEquals(await notified({ preferences: [{ user_id: FRIEND, muted: false, workout_notifications: false }] }), 0);
  assertEquals(await notified({ preferences: [{ user_id: FRIEND, muted: false, workout_notifications: true }] }), 1);
});

Deno.test("F-562 nothing is sent when a setting can't be read", async () => {
  for (const change of [{ preferences: reply({}, 500) }, { profiles: reply({}, 500) }, { users: reply({}, 500) }, { friendships: reply({}, 500) }]) {
    assertEquals(await notified(change), 0);
  }
});

Deno.test("F-562 an old import and a second entry within the hour stay quiet", async () => {
  const now = { id: WORKOUT, created_at: ago(0), started_at: ago(60), ended_at: ago(5) };
  assertEquals(await notified({ workouts: [{ ...now, started_at: ago(3000), ended_at: ago(2940) }] }), 0);
  assertEquals(await notified({ workouts: [now, { ...now, id: OTHER, created_at: ago(20) }] }), 0);
  assertEquals(await notified({ workouts: [now, { ...now, id: OTHER, created_at: ago(90) }] }), 1);
  assertEquals(await notified({ meals: [{ id: WORKOUT, created_at: ago(0), logged_at: ago(0) }, { id: OTHER, created_at: ago(2), logged_at: ago(2) }] }, meal), 0);
  assertEquals(await notified({ workouts: [] }), 0, "deleted before the alert");
});

Deno.test("F-562 a token is cleared only when Apple says the app is gone", async () => {
  for (const [status, cleared] of [[410, 1], [400, 0], [500, 0]]) {
    await withServer(world({ apns: reply({ reason: "x" }, status) }), async (calls) => {
      assertEquals(await (await call()).json(), { ok: true, notified: 0 });
      const updates = calls.filter(({ method }) => method === "PATCH");
      assertEquals(updates.length, cleared);
      if (cleared) {
        assertEquals(updates[0].url.searchParams.get("id"), `eq.${FRIEND}`);
        assertEquals(updates[0].url.searchParams.get("apns_token"), "eq.phone");
      }
    });
  }
});

Deno.test("F-562 a wrong secret or a malformed activity does nothing", async () => {
  await withServer({}, async (calls) => {
    assertEquals((await handle(post(activity))).status, 401);
    assertEquals((await handle(post(activity, { "x-webhook-secret": "wrong" }))).status, 401);
    for (const body of ["{", { ...activity, activityType: "sleep" }, { ...activity, userId: "x,to_user.neq.y" }, {}]) {
      assertEquals((await call(body)).status, 400);
    }
    assertEquals(calls.length, 0);
  });
});

Deno.test("a nudge reaches one friend, ignores the sharing choice and respects a mute", async () => {
  const nudge = (toUser: string) => ({ userId: ATHLETE, activityType: "nudge", summary: { id: WORKOUT, toUser, nudge: "climb" } });
  const users = [{ id: ATHLETE, display_name: "Sam" }, { id: FRIEND }];
  await withServer(world({ users }), async (calls) => {
    await call(nudge(FRIEND));
    const [push] = pushes(calls);
    const body = push.json() as { aps: { alert: { title: string; body: string } }; type: string };
    assertEquals([body.aps.alert.title, body.aps.alert.body, body.type], ["Sam sent you a nudge", "Want to climb?", "friend_nudge"]);
  });
  assertEquals(await notified({ users }, nudge(OTHER)), 0);
  assertEquals(await notified({ users, preferences: [{ user_id: FRIEND, muted: true }] }, nudge(FRIEND)), 0);
});
