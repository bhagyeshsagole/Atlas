import { assert, assertEquals, assertFalse } from "jsr:@std/assert@1.0.13";
import { accessToken, dayRow, isSigned, settings, type Sleep, wakeDay, workoutRow } from "../_shared/whoop.ts";
import { handle as connect } from "../whoop-connect/handler.ts";
import { handle as deleteAccount } from "../delete-account/handler.ts";
import { handle as webhook } from "../whoop-webhook/handler.ts";
import { ATHLETE, type Call, post, reply, token, withServer } from "./stub.ts";

for (const [name, value] of Object.entries({
  SUPABASE_URL: "http://project.invalid", SUPABASE_SERVICE_ROLE_KEY: "service",
  WHOOP_CLIENT_ID: "client", WHOOP_CLIENT_SECRET: "secret", WHOOP_REDIRECT_URL: "atlas://whoop",
})) Deno.env.set(name, value);

const SLEEP = "44444444-4444-4444-8444-444444444444";
const hour = 3_600_000;
const caller = { Authorization: token(ATHLETE) };
const fresh = { access_token: "good", refresh_token: "r1", expires_at: new Date(Date.now() + hour).toISOString(), status: "connected", provider_user: "9", user_id: ATHLETE };
const stale = { ...fresh, access_token: "old", expires_at: new Date(Date.now() - hour).toISOString() };
const sleep: Sleep = {
  id: SLEEP, cycle_id: 7, start: "2026-11-01T04:00:00Z", end: "2026-11-01T12:30:00Z", timezone_offset: "-06:00", nap: false, score_state: "SCORED",
  score: { respiratory_rate: 15, stage_summary: { total_light_sleep_time_milli: 4 * hour, total_slow_wave_sleep_time_milli: hour, total_rem_sleep_time_milli: 2 * hour, total_awake_time_milli: hour / 2, disturbance_count: 9 },
    sleep_needed: { baseline_milli: 7.5 * hour, need_from_sleep_debt_milli: hour, need_from_recent_strain_milli: hour / 2, need_from_recent_nap_milli: -hour }, sleep_performance_percentage: 88 },
};
const cycle = { id: 7, score_state: "SCORED", score: { strain: 13.2, kilojoule: 8368 }, step_count: 9100 };
const recovery = { sleep_id: SLEEP, score_state: "SCORED", score: { user_calibrating: false, recovery_score: 61, resting_heart_rate: 52, hrv_rmssd_milli: 71.5, spo2_percentage: 96, skin_temp_celsius: 33.7 } };
const workout = { id: SLEEP, sport_name: "running", start: sleep.end, end: "2026-11-01T13:30:00Z", score_state: "SCORED", score: { strain: 12, kilojoule: 4184, average_heart_rate: 150, max_heart_rate: 175, altitude_gain_meter: 40, zone_durations: { zone_two_milli: 600_000, zone_three_milli: 90_000 } } };

async function sign(body: string, at = String(Date.now()), secret = "secret"): Promise<Record<string, string>> {
  const encoder = new TextEncoder();
  const key = await crypto.subtle.importKey("raw", encoder.encode(secret), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  const signature = new Uint8Array(await crypto.subtle.sign("HMAC", key, encoder.encode(at + body)));
  return { "X-WHOOP-Signature": btoa(String.fromCharCode(...signature)), "X-WHOOP-Signature-Timestamp": at };
}
const event = (type: string, trace = "t1") => JSON.stringify({ user_id: 9, id: SLEEP, type, trace_id: trace });
async function deliver(body: string, headers?: Record<string, string>): Promise<Response> {
  let work: Promise<void> | undefined;
  const response = await webhook(post(body, headers ?? await sign(body)), (task) => work = task);
  await work;
  return response;
}
const to = (calls: Call[], method: string, path: string) => calls.filter((call) => call.method === method && call.url.pathname.startsWith(path));

Deno.test("WHOOP a night belongs to the local day of waking, and unscored values stay empty", () => {
  assertEquals(wakeDay(sleep), "2026-11-01");
  assertEquals(wakeDay({ end: "2026-11-01T03:00:00Z", timezone_offset: "-06:00" }), "2026-10-31");
  assertEquals(wakeDay({ end: "2026-11-01T20:00:00Z", timezone_offset: "+05:30" }), "2026-11-02");
  assertEquals(wakeDay({ end: "2026-11-01T20:00:00Z", timezone_offset: "Z" }), "2026-11-01");
  const row = dayRow(ATHLETE, sleep, recovery)!;
  assertEquals([row.sleep_hours, row.hrv_rmssd_ms, row.resting_heart_rate, row.recovery_score], [7, 71.5, 52, 61]);
  assertEquals([row.asleep_from, row.awake_at, row.light_minutes, row.deep_minutes, row.rem_minutes, row.awake_minutes, row.disturbances], [sleep.start, sleep.end, 240, 60, 120, 30, 9]);
  assertEquals([row.sleep_need_hours, row.sleep_performance, row.sleep_efficiency, row.blood_oxygen, row.skin_temperature_c, row.strain, row.steps], [8, 88, null, 96, 33.7, null, null]);
  const loaded = dayRow(ATHLETE, sleep, recovery, cycle)!;
  assertEquals([loaded.strain, loaded.energy_kcal, loaded.steps], [13.2, 2000, 9100]);
  assertEquals(dayRow(ATHLETE, sleep, recovery, { ...cycle, score_state: "PENDING_SCORE" })!.strain, null);
  const waiting = dayRow(ATHLETE, sleep, { ...recovery, score_state: "PENDING_SCORE" })!;
  assertEquals([waiting.hrv_rmssd_ms, waiting.recovery_score, waiting.sleep_hours], [null, null, 7]);
  assertEquals(dayRow(ATHLETE, { ...sleep, nap: true }, recovery), null);
  assertEquals(dayRow(ATHLETE, { ...sleep, score_state: "UNSCORABLE" }, recovery), null);
  const session = workoutRow(ATHLETE, workout);
  assertEquals([session.energy_kcal, session.climbed_m, session.zone_minutes], [1000, 40, [0, 0, 10, 1.5, 0, 0]]);
  assertEquals(workoutRow(ATHLETE, { ...workout, score_state: "UNSCORABLE" }).strain, null);
});

Deno.test("WHOOP only a recent signature over the exact body is accepted", async () => {
  const body = event("sleep.updated"), now = Date.now();
  const good = await sign(body, String(now));
  const check = (signature: string | null, at: string | null, text = body) => isSigned("secret", signature, at, text, now);
  assert(await check(good["X-WHOOP-Signature"], String(now)));
  assertFalse(await check(good["X-WHOOP-Signature"], String(now), body + " "));
  assertFalse(await check(good["X-WHOOP-Signature"], String(now + 1)));
  assertFalse(await check(null, String(now)));
  assertFalse(await check("%%%", String(now)));
  assertFalse(await check((await sign(body, String(now), "other"))["X-WHOOP-Signature"], String(now)));
  const old = String(now - 2 * 86_400_000);
  assertFalse(await check((await sign(body, old))["X-WHOOP-Signature"], old));
  await withServer({}, async (calls) => {
    assertEquals((await deliver(body, {})).status, 401);
    assertEquals(calls.length, 0);
  });
});

Deno.test("WHOOP a webhook is stored, applied once and marked", async () => {
  let stored = false;
  await withServer({
    "GET /rest/v1/wearable_connections": reply([fresh]),
    "POST /rest/v1/wearable_events": () => { const first = !stored; stored = true; return reply(first ? [{}] : [], 201); },
    "PATCH /rest/v1/wearable_events": reply(null, 204),
    "GET /developer/v2/activity/sleep/": reply(sleep),
    "GET /developer/v2/cycle/7/recovery": reply(recovery),
    "GET /rest/v1/wearable_days": reply([]),
    "POST /rest/v1/wearable_days": reply(null, 201),
  }, async (calls) => {
    for (let round = 0; round < 3; round++) assertEquals((await deliver(event("recovery.updated"))).status, 200);
    const written = to(calls, "POST", "/rest/v1/wearable_days");
    assertEquals(written.length, 1);
    assertEquals([written[0].json().day, written[0].json().hrv_rmssd_ms], ["2026-11-01", 71.5]);
    assertEquals(to(calls, "PATCH", "/rest/v1/wearable_events").length, 1);
  });
});

Deno.test("WHOOP a shorter second sleep doesn't replace the night, and a deletion clears it", async () => {
  await withServer({
    "GET /rest/v1/wearable_connections": reply([fresh]), "POST /rest/v1/wearable_events": reply([{}], 201), "PATCH /rest/v1/wearable_events": reply(null, 204),
    "GET /developer/v2/activity/sleep/": reply(sleep), "GET /developer/v2/cycle/7/recovery": reply({}, 404),
    "GET /rest/v1/wearable_days": reply([{ sleep_id: "longer", sleep_hours: 8 }]), "DELETE /rest/v1/wearable_days": reply(null, 204),
  }, async (calls) => {
    await deliver(event("sleep.updated"));
    assertEquals(to(calls, "POST", "/rest/v1/wearable_days").length, 0);
    await deliver(event("sleep.deleted", "t2"));
    assertEquals(to(calls, "DELETE", "/rest/v1/wearable_days")[0].url.searchParams.get("sleep_id"), `eq.${SLEEP}`);
  });
});

Deno.test("WHOOP strangers and new kinds of events are answered without work, and a database error asks for a retry", async () => {
  await withServer({ "GET /rest/v1/wearable_connections": reply([]) }, async (calls) => {
    assertEquals((await deliver(event("sleep.updated"))).status, 200);
    assertEquals((await deliver(event("body.updated"))).status, 200);
    assertEquals(calls.length, 1);
    const unsafe = JSON.stringify({ user_id: 9, id: "x&user_id=neq.1", type: "sleep.deleted", trace_id: "t" });
    assertEquals((await deliver(unsafe)).status, 400);
  });
  await withServer({ "GET /rest/v1/wearable_connections": reply({}, 500) }, async () => {
    assertEquals((await deliver(event("sleep.updated"))).status, 503);
  });
});

Deno.test("WHOOP two workers never refresh the same token", async () => {
  let connection = { ...stale }, locked = false, refreshes = 0;
  await withServer({
    "GET /rest/v1/wearable_connections": () => reply([connection]),
    "POST /rest/v1/rpc/lock_wearable_refresh": () => { const mine = !locked; locked = true; return reply(mine); },
    "PATCH /rest/v1/wearable_connections": (call) => { connection = { ...connection, ...call.json() } as typeof connection; locked = false; return reply(null, 204); },
    "POST /oauth/oauth2/token": async (call) => {
      refreshes++;
      assertEquals(new URLSearchParams(call.body).get("refresh_token"), "r1");
      await new Promise((resolve) => setTimeout(resolve, 5));
      return reply({ access_token: "new", refresh_token: "r2", expires_in: 3600, scope: "offline" });
    },
  }, async () => {
    const tokens = await Promise.all([1, 2, 3].map(() => accessToken(settings()!, ATHLETE, 5)));
    assertEquals([tokens, refreshes], [["new", "new", "new"], 1]);
  });
});

Deno.test("WHOOP a refused refresh asks for a new sign-in, and an outage keeps the connection", async () => {
  for (const [status, expected, code] of [[400, "needs_sign_in", "needs_sign_in"], [503, undefined, "try_later"]] as const) {
    let saved: string | undefined;
    await withServer({
      "GET /rest/v1/wearable_connections": reply([stale]), "POST /rest/v1/rpc/lock_wearable_refresh": reply(true),
      "PATCH /rest/v1/wearable_connections": (call) => { saved ??= call.json().status as string | undefined; return reply(null, 204); },
      "POST /oauth/oauth2/token": reply({ error: "invalid_grant" }, status),
    }, async () => {
      assertEquals((await (await connect(post({ action: "sync" }, caller))).json()).code, code);
      assertEquals(saved, expected);
    });
  }
});

Deno.test("WHOOP a connection needs the caller's own unused state", async () => {
  let states = 1;
  const routes = {
    "DELETE /rest/v1/wearable_states": (call: Call) => {
      assertEquals(call.url.searchParams.get("user_id"), `eq.${ATHLETE}`);
      return reply(states-- > 0 ? [{}] : []);
    },
    "POST /oauth/oauth2/token": reply({ access_token: "a", refresh_token: "r", expires_in: 3600, scope: "offline" }),
    "GET /developer/v2/user/profile/basic": reply({ user_id: 9, email: "private@example.invalid" }),
    "POST /rest/v1/wearable_connections": reply(null, 201),
  };
  await withServer(routes, async (calls) => {
    const finish = (consent?: boolean) => connect(post({ action: "finish", code: "c", state: "abcdefgh", consent }, caller));
    // Without the person's consent nothing is asked of WHOOP and the sign-in can still go on.
    assertEquals([(await (await finish()).json()).code, calls.length], ["consent", 0]);
    const first = await finish(true);
    assertEquals([first.status, await first.json()], [200, { status: "connected" }]);
    assertEquals((await finish(true)).status, 400);
    const saved = to(calls, "POST", "/rest/v1/wearable_connections");
    assertEquals([saved.length, saved[0].json().scopes, typeof saved[0].json().consented_at], [1, "offline", "string"]);
    assertFalse(saved[0].body.includes("private@"));
  });
  await withServer({}, async () => assertEquals((await connect(post({ action: "finish", code: "c", state: "x' or 1" }, caller))).status, 400));
  await withServer({ "DELETE /rest/v1/wearable_states": reply(null, 204), "POST /rest/v1/wearable_states": reply(null, 201) }, async () => {
    const url = new URL((await (await connect(post({ action: "start" }, caller))).json()).url);
    assertEquals([url.host, url.searchParams.get("state")!.length, url.searchParams.get("redirect_uri")], ["api.prod.whoop.com", 8, "atlas://whoop"]);
    assertFalse(url.href.includes("secret"));
  });
});

Deno.test("WHOOP the limit of members is said before the sign-in page, and never to someone who has a place", async () => {
  const start = async (others: number) => {
    let answer: Record<string, unknown> = {}, asked = "";
    await withServer({
      "GET /rest/v1/wearable_connections": reply(Array.from({ length: others }, (_, index) => ({ user_id: String(index) }))),
      "DELETE /rest/v1/wearable_states": reply(null, 204), "POST /rest/v1/wearable_states": reply(null, 201),
    }, async (calls) => {
      answer = await (await connect(post({ action: "start" }, caller))).json();
      asked = to(calls, "GET", "/rest/v1/wearable_connections")[0]?.url.search ?? "";
    });
    return { full: answer.full === true, url: typeof answer.url === "string", asked };
  };
  Deno.env.set("WHOOP_MEMBER_LIMIT", "10");
  try {
    const nine = await start(9), ten = await start(10);
    assertEquals([nine.full, nine.url, ten.full, ten.url], [false, true, true, false]);
    assert(ten.asked.includes("user_id=neq."));
  } finally {
    Deno.env.delete("WHOOP_MEMBER_LIMIT");
  }
  // Without a number nobody is stopped, and nothing is counted.
  assertEquals(await start(50), { full: false, url: true, asked: "" });
});

Deno.test("WHOOP a sync reads every page, waits out a short limit and keeps the longer night", async () => {
  let limited = true;
  await withServer({
    "GET /rest/v1/wearable_connections": reply([{ ...fresh, scopes: "read:cycles read:body_measurement offline" }]),
    "GET /developer/v2/cycle": reply({ records: [cycle] }), "GET /developer/v2/user/measurement/body": reply({ height_meter: 1.75, weight_kilogram: 70, max_heart_rate: 196 }),
    "GET /developer/v2/activity/sleep": (call) => call.url.searchParams.get("nextToken")
      ? reply({ records: [{ ...sleep, id: "short", score: { stage_summary: { total_light_sleep_time_milli: hour } } }] })
      : reply({ records: [sleep], next_token: "p2" }),
    "GET /developer/v2/recovery": () => { const wait = limited; limited = false; return wait ? reply({}, 429, { "X-RateLimit-Reset": "0" }) : reply({ records: [recovery] }); },
    "GET /developer/v2/activity/workout": reply({ records: [workout] }),
    "POST /rest/v1/wearable_days": reply(null, 201), "POST /rest/v1/wearable_workouts": reply(null, 201),
    "PATCH /rest/v1/wearable_connections": reply(null, 204), "DELETE /rest/v1/wearable_events": reply(null, 204),
  }, async (calls) => {
    const response = await connect(post({ action: "sync", days: 9000 }, caller));
    assertEquals(await response.json(), { days: 1, workouts: 1 });
    const rows = JSON.parse(to(calls, "POST", "/rest/v1/wearable_days")[0].body);
    assertEquals([rows.length, rows[0].sleep_id, rows[0].sleep_hours, rows[0].strain], [1, SLEEP, 7, 13.2]);
    const about = to(calls, "PATCH", "/rest/v1/wearable_connections").map((call) => call.json()).find((row) => row.last_sync_at)!;
    assertEquals([about.height_cm, about.weight_kg, about.max_heart_rate], [175, 70, 196]);
    const start = Date.parse(to(calls, "GET", "/developer/v2/recovery")[0].url.searchParams.get("start")!);
    assert(Date.now() - start < 61 * 86_400_000);
  });
});

Deno.test("WHOOP someone who allowed less gets less, and permissions are changed one by one", async () => {
  await withServer({
    "GET /rest/v1/wearable_connections": reply([fresh]), "GET /developer/v2/activity/": reply({ records: [] }), "GET /developer/v2/recovery": reply({ records: [] }),
    "PATCH /rest/v1/wearable_connections": reply(null, 204), "DELETE /rest/v1/wearable_events": reply(null, 204),
  }, async (calls) => {
    assertEquals(await (await connect(post({ action: "sync" }, caller))).json(), { days: 0, workouts: 0 });
    assertEquals(to(calls, "GET", "/developer/v2/cycle").length, 0);
  });
  await withServer({ "PATCH /rest/v1/wearable_connections": reply([{}]) }, async (calls) => {
    assertEquals((await connect(post({ action: "allow", ask: true }, caller))).status, 200);
    assertEquals((await connect(post({ action: "allow", assistants: false }, caller))).status, 200);
    const [ask, assistants] = calls;
    assertEquals([Object.keys(ask.json()), typeof ask.json().ask_at, assistants.json()], [["ask_at"], "string", { assistants_at: null }]);
    assertEquals(ask.url.searchParams.get("user_id"), `eq.${ATHLETE}`);
    assertEquals((await connect(post({ action: "allow" }, caller))).status, 400);
  });
  await withServer({ "PATCH /rest/v1/wearable_connections": reply([]) }, async () => assertEquals((await connect(post({ action: "allow", ask: true }, caller))).status, 409));
});

Deno.test("WHOOP deleting the Atlas account ends the connection first, and an outage doesn't stop it", async () => {
  for (const status of [204, 400]) {
    await withServer({
      "POST /storage/v1/object/list/": reply([]), "GET /rest/v1/wearable_connections": reply([fresh]),
      "DELETE /developer/v2/user/access": reply(status === 204 ? null : {}, status), "DELETE /auth/v1/admin/users/": reply({}),
    }, async (calls) => {
      assertEquals((await deleteAccount(post({}, caller))).status, 200);
      const order = calls.filter((call) => call.method === "DELETE").map((call) => call.url.pathname.split("/")[1]);
      assertEquals(order, ["developer", "auth"]);
    });
  }
});

Deno.test("WHOOP leaving works even when WHOOP is down, and nothing runs before the setup", async () => {
  await withServer({
    "GET /rest/v1/wearable_connections": reply([fresh]), "DELETE /developer/v2/user/access": reply({}, 400), "DELETE /rest/v1/wearable_connections": reply(null, 204),
  }, async (calls) => {
    assertEquals((await connect(post({ action: "disconnect" }, caller))).status, 200);
    assertEquals(to(calls, "DELETE", "/rest/v1/wearable_connections").length, 1);
  });
  Deno.env.delete("WHOOP_CLIENT_SECRET");
  await withServer({}, async () => {
    const response = await connect(post({ action: "start" }, caller));
    assertEquals([response.status, (await response.json()).code], [503, "needs_setup"]);
  });
  Deno.env.set("WHOOP_CLIENT_SECRET", "secret");
});
