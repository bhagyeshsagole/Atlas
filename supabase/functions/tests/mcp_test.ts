import { assert, assertEquals, assertFalse, assertMatch, assertStringIncludes } from "jsr:@std/assert@1.0.13";
import { handle } from "../mcp/handler.ts";
import { oneRepMax } from "../mcp/tools.ts";
import { ATHLETE, type Call, post, reply, withServer } from "./stub.ts";

Deno.env.set("SUPABASE_URL", "http://project.invalid");
Deno.env.set("SUPABASE_SERVICE_ROLE_KEY", "service");

const KEY = `atlas_${"k".repeat(43)}`;
const EARLIER = "2025-11-25", CURRENT = "2026-07-28";
const day = (back: number) => new Date(Date.now() - back * 86_400_000).toISOString().slice(0, 10);
const noon = (back: number) => `${day(back)}T12:00:00Z`;
const owner = (health = false, is_limited = false) => ({ "POST /rest/v1/rpc/use_assistant_key": reply([{ person: ATHLETE, health, is_limited }]) });

const meta = { "io.modelcontextprotocol/protocolVersion": CURRENT, "io.modelcontextprotocol/clientCapabilities": {} };
function current(method: string, params: Record<string, unknown> = {}, headers: Record<string, string> = {}): Request {
  return post({ jsonrpc: "2.0", id: 1, method, params: { ...params, _meta: meta } },
    { Authorization: `Bearer ${KEY}`, "MCP-Protocol-Version": CURRENT, "Mcp-Method": method, ...(typeof params.name === "string" ? { "Mcp-Name": params.name } : {}), ...headers });
}
const earlier = (method: string, params: Record<string, unknown> = {}, headers: Record<string, string> = {}) =>
  post({ jsonrpc: "2.0", id: 1, method, params }, { Authorization: `Bearer ${KEY}`, ...(method === "initialize" ? {} : { "MCP-Protocol-Version": EARLIER }), ...headers });
// deno-lint-ignore no-explicit-any
const read = async (response: Response): Promise<any> => await response.json();
async function tool(name: string, args: Record<string, unknown> = {}) {
  const { result } = await read(await handle(earlier("tools/call", { name, arguments: args })));
  return result.isError ? { error: result.content[0].text } : JSON.parse(result.content[0].text);
}
const reads = (calls: Call[]) => calls.filter((call) => !call.url.pathname.includes("/rpc/"));

const empty = {
  "GET /rest/v1/users": reply([{ preferred_unit: "lb", preferred_distance_unit: "km" }]), "GET /rest/v1/workouts": reply([]), "GET /rest/v1/workout_sets": reply([]),
  "GET /rest/v1/food_logs": reply([]), "GET /rest/v1/intake_logs": reply([]), "GET /rest/v1/nutrition_days": reply([]), "GET /rest/v1/nutrition_goals": reply([]),
  "GET /rest/v1/athlete_records": reply([]), "GET /rest/v1/body_weights": reply([]), "GET /rest/v1/journal_entries": reply([]),
  "GET /rest/v1/health_metrics": reply([]), "GET /rest/v1/wearable_connections": reply([]),
};

Deno.test("MCP only a working key gets in, and the key itself never leaves the function", async () => {
  await withServer({}, async (calls) => {
    for (const header of ["", "Bearer", `Bearer ${KEY}x`, `Bearer atlas_short`, `Basic ${KEY}`, `Bearer atlas_${"'".repeat(43)}`]) {
      const response = await handle(earlier("tools/list", {}, { Authorization: header }));
      assertEquals(response.status, 401);
      assertStringIncludes(response.headers.get("WWW-Authenticate")!, "Bearer");
    }
    assertEquals(calls.length, 0);
  });
  await withServer(owner(), async () => {
    const body = { jsonrpc: "2.0", id: 1, method: "ping" };
    for (const headers of [{ Authorization: KEY }, { "X-API-Key": KEY }] as Record<string, string>[]) assertEquals((await handle(post(body, headers))).status, 200);
  });
  await withServer({ "POST /rest/v1/rpc/use_assistant_key": reply([]) }, async (calls) => {
    assertEquals((await handle(earlier("tools/list"))).status, 401);
    assertMatch(String(calls[0].json().hash), /^[0-9a-f]{64}$/);
    assertFalse(calls[0].body.includes(KEY));
  });
  await withServer(owner(false, true), async () => assertEquals((await handle(earlier("tools/list"))).status, 429));
  await withServer({ "POST /rest/v1/rpc/use_assistant_key": reply({}, 500) }, async () => assertEquals((await handle(earlier("tools/list"))).status, 503));
});

Deno.test("MCP other methods, web pages and broken messages are refused", async () => {
  await withServer(owner(), async () => {
    for (const method of ["GET", "DELETE", "OPTIONS"]) {
      const response = await handle(new Request("http://functions.invalid/", { method, headers: { Authorization: `Bearer ${KEY}` } }));
      assertEquals([response.status, response.headers.get("Allow")], [405, "POST"]);
    }
    assertEquals((await handle(earlier("ping", {}, { Origin: "https://example.com" }))).status, 403);
    assertEquals((await handle(earlier("ping", {}, { Origin: "null" }))).status, 403);
    assertEquals((await handle(earlier("ping", {}, { Origin: "https://claude.ai" }))).status, 200);
    const head = { Authorization: `Bearer ${KEY}` };
    assertEquals((await handle(post("{", head))).status, 400);
    assertEquals((await handle(post([{ jsonrpc: "2.0", id: 1, method: "ping" }], head))).status, 400);
    assertEquals((await handle(post({ jsonrpc: "2.0", id: {}, method: "ping" }, head))).status, 400);
    assertEquals((await handle(post(JSON.stringify("x".repeat(70_000)), head))).status, 413);
    const note = await handle(post({ jsonrpc: "2.0", method: "notifications/initialized" }, head));
    assertEquals([note.status, await note.text()], [202, ""]);
  });
});

Deno.test("MCP the current protocol checks its headers and says what it supports", async () => {
  await withServer(owner(), async () => {
    const { result } = await read(await handle(current("server/discover")));
    assertEquals([result.resultType, result.cacheScope, result.supportedVersions[0]], ["complete", "public", CURRENT]);
    assertEquals(result._meta["io.modelcontextprotocol/serverInfo"].name, "atlas");
    const list = (await read(await handle(current("tools/list")))).result;
    assertEquals([list.resultType, list.cacheScope, typeof list.ttlMs], ["complete", "private", "number"]);

    const check = async (request: Request, status: number, code: number) => {
      const response = await handle(request);
      assertEquals([response.status, (await read(response)).error.code], [status, code]);
    };
    await check(current("tools/list", {}, { "Mcp-Method": "tools/call" }), 400, -32020);
    await check(current("tools/list", {}, { "MCP-Protocol-Version": EARLIER }), 400, -32020);
    await check(current("tools/call", { name: "get_goals" }, { "Mcp-Name": "get_food" }), 400, -32020);
    await check(current("tools/call", { name: "drop_everything" }), 400, -32602);
    await check(current("initialize"), 404, -32601);
    await check(current("resources/list"), 404, -32601);
    const headers = { Authorization: `Bearer ${KEY}`, "MCP-Protocol-Version": "2030-01-01", "Mcp-Method": "tools/list" };
    const later = await handle(post({ jsonrpc: "2.0", id: 1, method: "tools/list", params: { _meta: { ...meta, "io.modelcontextprotocol/protocolVersion": "2030-01-01" } } }, headers));
    const { error } = await read(later);
    assertEquals([later.status, error.code, error.data.requested, error.data.supported[0]], [400, -32022, "2030-01-01", CURRENT]);
    await check(post({ jsonrpc: "2.0", id: 1, method: "tools/list", params: {} }, { ...headers, "MCP-Protocol-Version": CURRENT }), 400, -32602);
  });
});

Deno.test("MCP the two protocols before it begin with a handshake", async () => {
  await withServer(owner(), async () => {
    for (const [asked, given] of [["2025-06-18", "2025-06-18"], [EARLIER, EARLIER], ["2024-11-05", EARLIER]]) {
      const { result } = await read(await handle(earlier("initialize", { protocolVersion: asked, capabilities: {}, clientInfo: { name: "test", version: "1" } })));
      assertEquals([result.protocolVersion, result.serverInfo.name, "resultType" in result], [given, "atlas", false]);
    }
    assertEquals((await read(await handle(earlier("ping")))).result, {});
    assertEquals((await read(await handle(earlier("prompts/list")))).error.code, -32601);
    assertEquals((await handle(earlier("tools/list", {}, { "MCP-Protocol-Version": "1900-01-01" }))).status, 400);
  });
});

Deno.test("MCP every tool only reads, and body data needs its own permission", async () => {
  const names = async () => {
    const { tools } = (await read(await handle(earlier("tools/list")))).result;
    // deno-lint-ignore no-explicit-any
    assert(tools.every((tool: any) => tool.annotations.readOnlyHint && !tool.annotations.destructiveHint && tool.inputSchema.additionalProperties === false && !("needsHealth" in tool)));
    return tools.map((tool: { name: string }) => tool.name);
  };
  await withServer(owner(false), async (calls) => {
    assertEquals(await names(), ["get_overview", "list_workouts", "get_exercise", "get_food", "get_goals"]);
    assertStringIncludes((await tool("get_body")).error, "doesn't include");
    assertEquals(reads(calls).length, 0);
  });
  await withServer({ ...owner(true), ...empty }, async (calls) => {
    assertEquals((await names()).at(-1), "get_body");
    for (const name of await names()) assertFalse("error" in await tool(name, name === "get_exercise" ? { name: "bench" } : {}), name);
    // Every read is a GET for this one person.
    for (const call of reads(calls)) {
      assertEquals(call.method, "GET");
      const owners = ["user_id", "workouts.user_id", "id"].map((name) => call.url.searchParams.getAll(name)).flat();
      assertEquals(owners, [`eq.${ATHLETE}`], call.url.pathname);
      // Whether WHOOP may be read is asked. Its days and its tokens stay out until the person allows them.
      if (call.url.pathname.includes("wearable")) assertEquals([call.url.pathname, call.url.searchParams.get("select")], ["/rest/v1/wearable_connections", "assistants_at"]);
    }
  });
});

Deno.test("MCP arguments are checked before anything is read", async () => {
  await withServer(owner(true), async (calls) => {
    for (const [name, args] of [
      ["get_food", { from: "yesterday" }], ["get_food", { from: "2026-02-30" }], ["get_food", { from: day(0), to: day(3) }], ["get_food", { from: "2020-01-01" }], ["get_food", { user_id: "x" }],
      ["get_food", { time_zone: "Mars/Olympus" }], ["get_food", { time_zone: 5 }], ["list_workouts", { type: "lift&user_id=neq.1" }], ["get_exercise", {}], ["get_exercise", { name: "**" }],
    ] as [string, Record<string, unknown>][]) assert("error" in await tool(name, args), `${name} ${JSON.stringify(args)}`);
    assertEquals(reads(calls).length, 0);
  });
  await withServer({ ...owner(), ...empty }, async (calls) => {
    await tool("get_exercise", { name: "bench*,(press)" });
    assertEquals(reads(calls).find((call) => call.url.pathname.endsWith("workout_sets"))!.url.searchParams.get("exercises.name"), "ilike.*bench*press*");
  });
});

const set = (kg: number, reps: number, more = {}) => ({ weight_kg: kg, reps, is_warmup: false, rpe: null, rir: null, set_kind: null, load_kind: null, is_each_hand: false, exercises: { name: "Bench Press" }, ...more });
const lift = { id: "1", workout_type: "lift", workout_subtype: null, title: "Push", started_at: noon(1), ended_at: null, duration_seconds: 3600, calories_burned: 400, apple_health_id: "h1", run_details: null, workout_sets: [set(100, 5), set(40, 10, { is_warmup: true })], climbing_logs: [] };
const run = { ...lift, id: "2", workout_type: "run", title: "Run", apple_health_id: "h2", duration_seconds: 1800, run_details: { distance_km: 5, avg_heart_rate: 150 }, workout_sets: [] };

Deno.test("MCP without permission, numbers from Apple Health stay out", async () => {
  const routes = { ...empty, "GET /rest/v1/workouts": reply([lift, run]) };
  await withServer({ ...owner(false), ...routes }, async () => {
    const { workouts, notes } = await tool("list_workouts");
    assertEquals(workouts, [{ day: day(1), type: "lift", title: "Push", exercises: [{ name: "Bench Press", working_sets: 1, reps: 5, heaviest: 220.5, unit: "lb" }] }]);
    assertStringIncludes(notes[0], "1 workout from Apple Health");
  });
  await withServer({ ...owner(true), ...routes }, async () => {
    const { workouts } = await tool("list_workouts");
    assertEquals([workouts[0].minutes, workouts[0].kcal, workouts[1].distance, workouts[1].distance_unit, workouts[1].average_heart_rate], [60, 400, 5, "km", 150]);
  });
});

Deno.test("MCP the estimated maximum is the one from the app", async () => {
  assertEquals(oneRepMax(set(100, 1)), 100);
  assertEquals(Math.round(oneRepMax(set(100, 5))! * 10), 1167);
  assertEquals(Math.round(oneRepMax(set(100, 5, { rpe: 8 }))! * 10), 1233);
  assertEquals(oneRepMax(set(100, 16)), null);
  assertEquals(oneRepMax(set(20, 5, { load_kind: "added" })), null);
  assertEquals(oneRepMax(set(100, 5, { set_kind: "drop" })), null);
  const at = (back: number) => ({ workouts: { started_at: noon(back) } });
  await withServer({ ...owner(), ...empty, "GET /rest/v1/workout_sets": reply([set(100, 5, at(1)), set(90, 8, at(1)), set(95, 5, at(8)), set(60, 5, { ...at(8), is_warmup: true }), set(300, 5, at(400))]) }, async () => {
    const { exercises } = await tool("get_exercise", { name: "bench" });
    assertEquals(exercises[0].sessions.map((one: Record<string, unknown>) => [one.day, one.working_sets, one.heaviest]), [[day(1), 2, 220.5], [day(8), 1, 209.4]]);
  });
});

Deno.test("MCP a day follows the person's time zone, and nothing unknown becomes a zero", async () => {
  const meal = (logged_at: string, calories: number | null) => ({ logged_at, calories, protein_g: 30, carbs_g: null, fat_g: null, fiber_g: null });
  const late = `${day(2)}T03:30:00Z`;
  await withServer({ ...owner(), ...empty, "GET /rest/v1/food_logs": reply([meal(late, 500), meal(late, null)]), "GET /rest/v1/nutrition_days": reply([{ day: day(3), is_complete: false }]) }, async () => {
    const found = await tool("get_food", { time_zone: "America/Chicago" });
    assertEquals(found.days, [{ day: day(3), meals: 2, kcal: 500, protein_g: 60, is_complete: false, meals_without_kcal: 1 }]);
    assertEquals(found.target, null);
    assertEquals((await tool("get_food", { time_zone: "UTC" })).days[0].day, day(2));
  });
});

Deno.test("MCP goals show what is saved, and goals about the body need permission", async () => {
  const goal = (kind: unknown, more = {}) => ({ payload: { id: "g", kind, startedOn: day(20), start: 100, target: 110, length: 8, pauses: [], closed: [], leads: false, ...more } });
  const exercise = "44444444-4444-4444-8444-444444444444";
  const closed = [{ number: 1, slots: ["done", "done", "missed"], needed: 3, result: "missed", mark: { expected: 101, measured: 100.5, isLowerBetter: false } }];
  const routes = {
    ...empty, "GET /rest/v1/athlete_records": reply([goal({ lift: { exercise: exercise.toUpperCase() } }, { closed, leads: true }), goal({ sleep: {} }, { start: 6.5, target: 7.5 }), goal({ run: { meters: 5000 } }, { start: 1800, target: 1500, end: { finished: { _0: day(2) } } })]),
    "GET /rest/v1/workout_sets": reply([{ exercise_id: exercise, exercises: { name: "Bench Press" } }]),
  };
  await withServer({ ...owner(), ...routes }, async () => {
    const { goals, notes } = await tool("get_goals");
    assertEquals(goals.length, 2);
    assertEquals([goals[0].exercise, goals[0].start, goals[0].unit, goals[0].state, goals[0].leads], ["Bench Press", 220.5, "lb", "active", true]);
    assertEquals(goals[0].finished_weeks, [{ week: 1, result: "missed", steps_done: 2, steps_needed: 3, expected: 222.7, measured: 221.6 }]);
    assertEquals([goals[1].distance_m, goals[1].target, goals[1].state, goals[1].ended_on], [5000, 1500, "finished", day(2)]);
    assertStringIncludes(notes[0], "1 goal about sleep or weight");
  });
  await withServer({ ...owner(true), ...routes }, async () => assertEquals((await tool("get_goals")).goals[1].target, 7.5));
  // What a strap may have measured isn't passed on.
  const night = [{ number: 1, slots: ["done"], needed: 1, result: "reached", mark: { expected: 6.75, measured: 6.9, isLowerBetter: false } }];
  await withServer({ ...owner(true), ...empty, "GET /rest/v1/athlete_records": reply([goal({ sleep: {} }, { start: 6.5, target: 7.5, closed: night })]) }, async () => {
    assertEquals((await tool("get_goals")).goals[0].finished_weeks, [{ week: 1, result: "reached", steps_done: 1, steps_needed: 1, expected: 6.75 }]);
  });
});

Deno.test("MCP a typed night corrects the measured one, and a day without a value stays empty", async () => {
  const saved = (back: number, more = {}) => ({ date: day(back), sleep_hours: null, hrv_ms: null, resting_heart_rate: null, steps: null, ...more });
  await withServer({
    ...owner(true), ...empty,
    "GET /rest/v1/athlete_records": reply([{ payload: { day: day(1), hours: 7.5 } }, { payload: { day: day(90), hours: 5 } }]),
    "GET /rest/v1/health_metrics": reply([saved(0), saved(1, { sleep_hours: 6.04, hrv_ms: 61.26 }), saved(2, { sleep_hours: 8.02, resting_heart_rate: 51.6, steps: 9000 })]),
  }, async () => {
    const { nights, signals, notes } = await tool("get_body");
    assertEquals(nights, [{ day: day(1), hours: 7.5, source: "typed in" }, { day: day(2), hours: 8, source: "Apple Health" }]);
    assertEquals(signals, [{ day: day(1), hrv_ms: 61.3 }, { day: day(2), resting_pulse: 52, steps: 9000 }]);
    assertStringIncludes(notes[0], "days can be missing");
  });
});

Deno.test("MCP WHOOP days need their own permission, and only their owner's are asked for", async () => {
  const strap = { day: day(1), recovery_score: 61, hrv_rmssd_ms: 71.46, sleep_hours: 7.04, strain: null, is_calibrating: false };
  for (const [connection, count, days] of [[{ assistants_at: null }, 0, undefined], [{ assistants_at: noon(3) }, 1, [{ day: day(1), recovery_score: 61, hrv_rmssd_ms: 71.5, sleep_hours: 7 }]]] as const) {
    await withServer({ ...owner(true), ...empty, "GET /rest/v1/wearable_connections": reply([connection]), "GET /rest/v1/wearable_days": reply([strap]) }, async (calls) => {
      const answer = await tool("get_body"), asked = calls.filter((call) => call.url.pathname === "/rest/v1/wearable_days");
      assertEquals([asked.length, answer.whoop], [count, days]);
      if (count) assertEquals(asked[0].url.searchParams.get("user_id"), `eq.${ATHLETE}`);
      assertStringIncludes(answer.notes.join(" "), count ? "RMSSD" : "hasn't allowed");
    });
  }
});

Deno.test("MCP a database that doesn't answer is an error the assistant can read", async () => {
  await withServer({ ...owner(), ...empty, "GET /rest/v1/food_logs": reply({ message: "secret detail" }, 500) }, async () => {
    const { error } = await tool("get_food");
    assertStringIncludes(error, "couldn't read");
    assertFalse(error.includes("secret"));
  });
});
