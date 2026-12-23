// WHOOP API v2. Field names come from https://api.prod.whoop.com/developer/doc/openapi.json (read 2026-12-23).
// Nothing here logs a token, a person or a measurement.

const API = "https://api.prod.whoop.com/developer";
const TOKENS = "https://api.prod.whoop.com/oauth/oauth2/token";
export const SCOPES = "read:recovery read:sleep read:workout read:profile offline";

/** The person has to sign in to WHOOP again. */
export class NeedsSignIn extends Error {}
/** WHOOP or the database is busy. Trying again later can work. */
export class TryLater extends Error {}

export type Settings = { url: string; key: string; client: string; secret: string; redirect: string };

export function settings(): Settings | null {
  const [url, key, client, secret, redirect] =
    ["SUPABASE_URL", "SUPABASE_SERVICE_ROLE_KEY", "WHOOP_CLIENT_ID", "WHOOP_CLIENT_SECRET", "WHOOP_REDIRECT_URL"].map((name) => Deno.env.get(name) ?? "");
  return url && key && client && secret && redirect ? { url, key, client, secret, redirect } : null;
}

export async function database(at: Settings, method: string, path: string, body?: unknown, prefer = "return=minimal"): Promise<Response> {
  const response = await fetch(`${at.url}/rest/v1/${path}`, {
    method,
    headers: { apikey: at.key, Authorization: `Bearer ${at.key}`, "Content-Type": "application/json", Prefer: prefer },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  if (!response.ok && response.status !== 409) {
    await response.body?.cancel();
    throw new TryLater(`database ${response.status}`);
  }
  return response;
}

async function rows<T>(at: Settings, path: string): Promise<T[]> {
  return await (await database(at, "GET", path)).json() as T[];
}

// Tokens ---------------------------------------------------------------------------

export type Tokens = { access_token: string; refresh_token: string; expires_in: number; scope: string };

export async function requestTokens(at: Settings, fields: Record<string, string>): Promise<Tokens> {
  const response = await fetch(TOKENS, {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({ ...fields, client_id: at.client, client_secret: at.secret }),
  });
  if (!response.ok) {
    await response.body?.cancel();
    if (response.status >= 400 && response.status < 500 && response.status !== 429) throw new NeedsSignIn();
    throw new TryLater(`tokens ${response.status}`);
  }
  const tokens = await response.json() as Partial<Tokens>;
  if (!tokens.access_token || !tokens.refresh_token) throw new NeedsSignIn();
  return { access_token: tokens.access_token, refresh_token: tokens.refresh_token, expires_in: tokens.expires_in ?? 3600, scope: tokens.scope ?? SCOPES };
}

const expiry = (tokens: Tokens) => new Date(Date.now() + tokens.expires_in * 1000).toISOString();
export const tokenColumns = (tokens: Tokens) => ({
  access_token: tokens.access_token, refresh_token: tokens.refresh_token, expires_at: expiry(tokens), scopes: tokens.scope,
  status: "connected", refresh_locked_until: null,
});

type Connection = { access_token: string; refresh_token: string; expires_at: string; status: string };

/** Each refresh replaces both tokens, and two at once cancel each other. The database lets one caller refresh. */
export async function accessToken(at: Settings, user: string, pause = 1000): Promise<string> {
  for (let attempt = 0; attempt < 8; attempt++) {
    const [connection] = await rows<Connection>(at, `wearable_connections?user_id=eq.${user}&provider=eq.whoop&select=access_token,refresh_token,expires_at,status`);
    if (!connection || connection.status !== "connected") throw new NeedsSignIn();
    if (Date.parse(connection.expires_at) > Date.now() + 60_000) return connection.access_token;
    const locked = await (await database(at, "POST", "rpc/lock_wearable_refresh", { person: user, source: "whoop" })).json();
    if (locked !== true) {
      await new Promise((resolve) => setTimeout(resolve, pause));
      continue;
    }
    const row = `wearable_connections?user_id=eq.${user}&provider=eq.whoop`;
    // Someone may have refreshed between the read and the lock. Their token is the only good one now.
    const [current] = await rows<Connection>(at, `${row}&select=access_token,refresh_token,expires_at,status`);
    if (!current) throw new NeedsSignIn();
    if (current.refresh_token !== connection.refresh_token) {
      await database(at, "PATCH", row, { refresh_locked_until: null });
      continue;
    }
    try {
      const tokens = await requestTokens(at, { grant_type: "refresh_token", refresh_token: current.refresh_token, scope: "offline" });
      await database(at, "PATCH", row, tokenColumns(tokens));
      return tokens.access_token;
    } catch (error) {
      await database(at, "PATCH", row, error instanceof NeedsSignIn ? { status: "needs_sign_in", refresh_locked_until: null } : { refresh_locked_until: null });
      throw error;
    }
  }
  throw new TryLater("refresh is taking too long");
}

// Reading --------------------------------------------------------------------------

/** Null means that WHOOP has no such record. */
export async function whoop<T>(token: string, path: string, method = "GET"): Promise<T | null> {
  for (let attempt = 0;; attempt++) {
    const response = await fetch(`${API}${path}`, { method, headers: { Authorization: `Bearer ${token}` } });
    if (response.ok) return response.status === 204 ? null : await response.json() as T;
    await response.body?.cancel();
    if (response.status === 404) return null;
    if (response.status === 401) throw new NeedsSignIn();
    const reset = Number(response.headers.get("X-RateLimit-Reset"));
    // A short wait is worth it. A long one is left to the next sync.
    const wait = response.status === 429 ? (reset >= 0 ? reset * 1000 : 1000) : 250 * 2 ** attempt;
    if (attempt >= 2 || wait > 5000 || (response.status !== 429 && response.status < 500)) throw new TryLater(`whoop ${response.status}`);
    await new Promise((resolve) => setTimeout(resolve, wait));
  }
}

async function pages<T>(token: string, path: string, start: string): Promise<T[]> {
  const all: T[] = [];
  let next = "";
  for (let page = 0; page < 40; page++) {
    const query = new URLSearchParams({ limit: "25", start, ...(next ? { nextToken: next } : {}) });
    const answer = await whoop<{ records?: T[]; next_token?: string }>(token, `${path}?${query}`);
    all.push(...answer?.records ?? []);
    if (!answer?.next_token || answer.next_token === next) return all;
    next = answer.next_token;
  }
  return all;
}

export type Sleep = {
  id: string; cycle_id: number; start: string; end: string; timezone_offset: string; nap: boolean; score_state: string;
  score?: {
    respiratory_rate?: number;
    stage_summary?: { total_light_sleep_time_milli?: number; total_slow_wave_sleep_time_milli?: number; total_rem_sleep_time_milli?: number };
  };
};
export type Recovery = {
  sleep_id: string; score_state: string;
  score?: { user_calibrating?: boolean; recovery_score?: number; resting_heart_rate?: number; hrv_rmssd_milli?: number };
};
export type Workout = {
  id: string; sport_name?: string; start: string; end: string; score_state: string;
  score?: { strain?: number; average_heart_rate?: number; max_heart_rate?: number; kilojoule?: number; distance_meter?: number };
};

/** The date on the wall where the person woke up. */
export function wakeDay(sleep: Pick<Sleep, "end" | "timezone_offset">): string {
  const offset = sleep.timezone_offset?.match(/^([+-])(\d{2}):?(\d{2})$/);
  const minutes = offset ? (offset[1] === "-" ? -1 : 1) * (Number(offset[2]) * 60 + Number(offset[3])) : 0;
  return new Date(Date.parse(sleep.end) + minutes * 60_000).toISOString().slice(0, 10);
}

const positive = (value?: number) => value !== undefined && value > 0 ? value : null;

/** Null for a nap and for a night WHOOP hasn't scored. A missing value stays null and never becomes zero. */
export function dayRow(user: string, sleep: Sleep, recovery?: Recovery | null) {
  if (sleep.nap || sleep.score_state !== "SCORED") return null;
  const stages = sleep.score?.stage_summary;
  const asleep = (stages?.total_light_sleep_time_milli ?? 0) + (stages?.total_slow_wave_sleep_time_milli ?? 0) + (stages?.total_rem_sleep_time_milli ?? 0);
  const score = recovery?.score_state === "SCORED" ? recovery.score : undefined;
  return {
    user_id: user, provider: "whoop", day: wakeDay(sleep), sleep_id: sleep.id,
    hrv_rmssd_ms: positive(score?.hrv_rmssd_milli), resting_heart_rate: positive(score?.resting_heart_rate),
    recovery_score: score?.recovery_score ?? null, sleep_hours: positive(asleep / 3_600_000),
    respiratory_rate: positive(sleep.score?.respiratory_rate), is_calibrating: score?.user_calibrating ?? false,
    updated_at: new Date().toISOString(),
  };
}

export function workoutRow(user: string, workout: Workout) {
  const score = workout.score_state === "SCORED" ? workout.score : undefined;
  return {
    user_id: user, provider: "whoop", id: workout.id, sport: workout.sport_name ?? null, started_at: workout.start, ended_at: workout.end,
    strain: score?.strain ?? null, average_heart_rate: positive(score?.average_heart_rate), max_heart_rate: positive(score?.max_heart_rate),
    energy_kcal: score?.kilojoule === undefined ? null : Math.round(score.kilojoule / 4.184), distance_m: score?.distance_meter ?? null,
    updated_at: new Date().toISOString(),
  };
}

const merge = "resolution=merge-duplicates,return=minimal";

/** Fetches the last days again. It repairs missed webhooks and can run any number of times. */
export async function sync(at: Settings, user: string, days: number): Promise<{ days: number; workouts: number }> {
  const started = new Date().toISOString();
  const token = await accessToken(at, user);
  const start = new Date(Date.now() - Math.min(Math.max(days, 1), 60) * 86_400_000).toISOString();
  const [sleeps, recoveries, workouts] = await Promise.all([
    pages<Sleep>(token, "/v2/activity/sleep", start), pages<Recovery>(token, "/v2/recovery", start), pages<Workout>(token, "/v2/activity/workout", start),
  ]);
  const bySleep = new Map(recoveries.map((recovery) => [recovery.sleep_id, recovery]));
  const nights = new Map<string, NonNullable<ReturnType<typeof dayRow>>>();
  for (const sleep of sleeps) {
    const row = dayRow(user, sleep, bySleep.get(sleep.id));
    // Someone who slept twice has two nights with one date. The longer one counts.
    if (row && (row.sleep_hours ?? 0) >= (nights.get(row.day)?.sleep_hours ?? 0)) nights.set(row.day, row);
  }
  if (nights.size) await database(at, "POST", "wearable_days?on_conflict=user_id,provider,day", [...nights.values()], merge);
  if (workouts.length) await database(at, "POST", "wearable_workouts?on_conflict=user_id,provider,id", workouts.map((workout) => workoutRow(user, workout)), merge);
  const [connection] = await rows<{ provider_user: string }>(at, `wearable_connections?user_id=eq.${user}&provider=eq.whoop&select=provider_user`);
  if (connection) {
    await database(at, "PATCH", `wearable_connections?user_id=eq.${user}&provider=eq.whoop`, { last_sync_at: started });
    // This sync covered every event that arrived before it began.
    await database(at, "DELETE", `wearable_events?provider=eq.whoop&provider_user=eq.${connection.provider_user}&received_at=lt.${started}`);
  }
  return { days: nights.size, workouts: workouts.length };
}

/** Applies one webhook. Recovery events carry the ID of their sleep. */
export async function apply(at: Settings, user: string, kind: string, id: string): Promise<void> {
  const mine = `user_id=eq.${user}&provider=eq.whoop`;
  switch (kind) {
    case "workout.deleted":
      await database(at, "DELETE", `wearable_workouts?${mine}&id=eq.${id}`);
      return;
    case "sleep.deleted":
      await database(at, "DELETE", `wearable_days?${mine}&sleep_id=eq.${id}`);
      return;
    case "recovery.deleted":
      await database(at, "PATCH", `wearable_days?${mine}&sleep_id=eq.${id}`, { recovery_score: null, hrv_rmssd_ms: null, resting_heart_rate: null, is_calibrating: false });
      return;
    case "workout.updated": {
      const workout = await whoop<Workout>(await accessToken(at, user), `/v2/activity/workout/${id}`);
      if (workout) await database(at, "POST", "wearable_workouts?on_conflict=user_id,provider,id", workoutRow(user, workout), merge);
      return;
    }
    case "sleep.updated":
    case "recovery.updated": {
      const token = await accessToken(at, user);
      const sleep = await whoop<Sleep>(token, `/v2/activity/sleep/${id}`);
      if (!sleep) return;
      const recovery = await whoop<Recovery>(token, `/v2/cycle/${sleep.cycle_id}/recovery`);
      const row = dayRow(user, sleep, recovery?.sleep_id === id ? recovery : null);
      if (!row) return;
      const [stored] = await rows<{ sleep_id: string; sleep_hours: number | null }>(at, `wearable_days?${mine}&day=eq.${row.day}&select=sleep_id,sleep_hours`);
      if (stored && stored.sleep_id !== id && (stored.sleep_hours ?? 0) > (row.sleep_hours ?? 0)) return;
      await database(at, "POST", "wearable_days?on_conflict=user_id,provider,day", row, merge);
    }
  }
}

/** Tells WHOOP to forget the connection. A failure never stops someone from leaving. */
export async function revoke(at: Settings, user: string): Promise<void> {
  try {
    await whoop(await accessToken(at, user), "/v2/user/access", "DELETE");
  } catch (error) {
    if (!(error instanceof NeedsSignIn)) console.error("whoop access was not revoked");
  }
}

// Webhook signature ----------------------------------------------------------------

const DAY = 86_400_000;

/** Base64 of HMAC-SHA256 over the timestamp and the raw body. WHOOP retries for about an hour and trace_id stops repeats. */
export async function isSigned(secret: string, signature: string | null, timestamp: string | null, body: string, now = Date.now()): Promise<boolean> {
  if (!signature || !timestamp || !/^\d{13}$/.test(timestamp) || Math.abs(now - Number(timestamp)) > DAY) return false;
  const encoder = new TextEncoder();
  const key = await crypto.subtle.importKey("raw", encoder.encode(secret), { name: "HMAC", hash: "SHA-256" }, false, ["verify"]);
  try {
    const bytes = Uint8Array.from(atob(signature), (character) => character.charCodeAt(0));
    return await crypto.subtle.verify("HMAC", key, bytes, encoder.encode(timestamp + body));
  } catch {
    return false;
  }
}
