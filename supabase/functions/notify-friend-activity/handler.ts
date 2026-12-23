import { createClient, type SupabaseClient } from "jsr:@supabase/supabase-js@2";
import { importPKCS8, SignJWT } from "npm:jose@5.9.6";
import { json } from "../_shared/http.ts";

type ActivityType = "workout" | "meal" | "nudge";
type Summary = {
  id?: string;
  workoutType?: string | null;
  title?: string | null;
  durationSeconds?: number | null;
  mealType?: string | null;
  calories?: number | null;
  proteinG?: number | null;
  toUser?: string | null;
  nudge?: string | null;
};
type Push = { title: string; body: string; category: string; collapseId: string; data: Record<string, unknown> };

const HOUR = 3_600_000;
// Importing old workouts from Apple Health inserts rows too. Those are not news.
const NEWS_AGE = 6 * HOUR;

function workoutLabel(type?: string | null): string {
  switch (type) {
    case "lift": return "Strength training";
    case "run": return "Run";
    case "swim": return "Swim";
    case "climb": return "Climbing";
    default: return "Workout";
  }
}

function formatDuration(seconds: number): string {
  const hours = Math.floor(seconds / 3600);
  const minutes = Math.floor((seconds % 3600) / 60);
  return hours > 0 ? `${hours}h${minutes > 0 ? ` ${minutes}m` : ""}` : `${minutes}m`;
}

function mealLabel(type?: string | null): string {
  switch (type) {
    case "breakfast": return "breakfast";
    case "lunch": return "lunch";
    case "dinner": return "dinner";
    case "snack": return "a snack";
    case "pre_workout": return "a pre-workout meal";
    case "post_workout": return "a post-workout meal";
    default: return "a meal";
  }
}

function nudgeLabel(kind?: string | null): string {
  switch (kind) {
    case "climb": return "Want to climb?";
    case "run": return "Want to run?";
    case "rest": return "Take a rest day.";
    default: return "Want to train?";
  }
}

function compose(kind: ActivityType, sender: string, name: string, summary: Summary): Push {
  if (kind === "nudge") {
    return {
      title: `${name} sent you a nudge`,
      body: nudgeLabel(summary.nudge),
      category: "friend-nudge",
      collapseId: `friend-nudge-${sender}`,
      data: { type: "friend_nudge", friendId: sender },
    };
  }
  if (kind === "workout") {
    const label = summary.title || workoutLabel(summary.workoutType);
    return {
      title: `${name} just finished a workout`,
      body: summary.durationSeconds ? `${label}, ${formatDuration(summary.durationSeconds)}` : label,
      category: "friend-workout",
      collapseId: `friend-workout-${summary.id ?? sender}`,
      data: { type: "friend_workout", friendId: sender, ...(summary.id ? { workoutId: summary.id } : {}) },
    };
  }
  const calories = summary.calories != null ? `${summary.calories} cal` : "";
  const protein = summary.proteinG != null && summary.proteinG > 0 ? `${Math.round(summary.proteinG)}g protein` : "";
  return {
    title: `${name} logged ${mealLabel(summary.mealType)}`,
    body: [calories, protein].filter(Boolean).join(", ") || "Open Atlas to see it.",
    category: "friend-meal",
    collapseId: `friend-meal-batch-${sender}`,
    data: { type: "friend_meal", friendId: sender },
  };
}

// Apple refuses providers that sign a new token more than once every 20 minutes.
let signed: { token: string; at: number } | null = null;

async function apnsToken(): Promise<string> {
  if (signed && Date.now() - signed.at < 40 * 60_000) return signed.token;
  const key = await importPKCS8(Deno.env.get("APNS_SIGNING_KEY")!.replaceAll("\\n", "\n"), "ES256");
  const token = await new SignJWT({})
    .setProtectedHeader({ alg: "ES256", kid: Deno.env.get("APNS_KEY_ID")! })
    .setIssuer(Deno.env.get("APNS_TEAM_ID")!)
    .setIssuedAt()
    .sign(key);
  signed = { token, at: Date.now() };
  return token;
}

/** The HTTP status from Apple, or 0 when it could not be reached. */
async function send(device: string, push: Push, token: string): Promise<number> {
  try {
    const response = await fetch(`https://api.push.apple.com/3/device/${device}`, {
      method: "POST",
      headers: {
        "authorization": `bearer ${token}`,
        "apns-topic": Deno.env.get("APNS_BUNDLE_ID") ?? "com.bhagyesh.Atlas.dev",
        "apns-push-type": "alert",
        "apns-priority": "10",
        // The app gives its own alert the same identifier, so a second one replaces the first.
        "apns-collapse-id": push.collapseId,
        "content-type": "application/json",
      },
      body: JSON.stringify({
        aps: { alert: { title: push.title, body: push.body }, sound: "default", category: push.category },
        ...push.data,
      }),
    });
    const text = await response.text();
    if (!response.ok) console.error("APNs rejected push", response.status, text.slice(0, 200));
    return response.status;
  } catch {
    console.error("APNs could not be reached");
    return 0;
  }
}

function data<Value>(result: { data: Value; error: unknown }): NonNullable<Value> {
  if (result.error || result.data == null) throw result.error ?? new Error("Empty reply");
  return result.data;
}

/** False for an old entry, and for one that follows another within the hour. */
// deno-lint-ignore no-explicit-any
async function isNews(admin: SupabaseClient<any>, kind: ActivityType, sender: string, id?: string): Promise<boolean> {
  const [table, happened] = kind === "workout" ? ["workouts", "ended_at,started_at"] : ["food_logs", "logged_at"];
  const recent = data(
    await admin.from(table).select(`id,created_at,${happened}`)
      .eq("user_id", sender).order("created_at", { ascending: false }).limit(10),
  ) as unknown as Record<string, string | null>[];
  const index = id ? recent.findIndex((row) => row.id === id) : 0;
  const entry = recent[index];
  // More than ten newer rows, or a row that is already gone.
  if (!entry) return false;
  const created = Date.parse(entry.created_at!);
  const when = Date.parse(entry.ended_at ?? entry.started_at ?? entry.logged_at ?? entry.created_at!);
  if (created - when > NEWS_AGE) return false;
  const previous = recent[index + 1];
  return !previous || created - Date.parse(previous.created_at!) >= HOUR;
}

export async function handle(request: Request): Promise<Response> {
  if (request.method !== "POST") return json({ error: "Method not allowed" }, 405);
  // The database calls this without a user token, so the shared secret is the only check.
  const secret = Deno.env.get("FRIEND_ACTIVITY_WEBHOOK_SECRET") ?? "";
  if (!secret || request.headers.get("x-webhook-secret") !== secret) return json({ error: "Unauthorized" }, 401);

  let sender: string | undefined;
  let kind: ActivityType | undefined;
  let summary: Summary;
  try {
    ({ userId: sender, activityType: kind, summary = {} } = await request.json());
  } catch {
    return json({ error: "Invalid activity" }, 400);
  }
  if (!sender || !/^[0-9a-f-]{36}$/i.test(sender) || (kind !== "workout" && kind !== "meal" && kind !== "nudge")) {
    return json({ error: "Invalid activity" }, 400);
  }

  try {
    const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
      auth: { persistSession: false },
    });
    const friendships = data(
      await admin.from("friendships").select("from_user,to_user").eq("status", "accepted")
        .or(`from_user.eq.${sender},to_user.eq.${sender}`),
    ) as { from_user: string; to_user: string }[];
    const friends = [...new Set(friendships.map((row) => row.from_user === sender ? row.to_user : row.from_user))];
    if (friends.length === 0) return json({ ok: true, notified: 0 });

    // Both people have to share this kind of activity.
    const shareColumn = kind === "workout" ? "share_workouts" : "share_meals";
    const people = data(
      await admin.from("users").select("id,display_name,sharing_consent_at,share_workouts,share_meals").in("id", [sender, ...friends]),
    ) as Record<string, unknown>[];
    const sharing = people.filter((row) => row.sharing_consent_at != null && row[shareColumn] === true).map((row) => row.id as string);
    // A nudge carries no activity, so it needs the friendship and not the sharing choice.
    const isNudge = kind === "nudge";
    const recipients = isNudge ? friends.filter((id) => id === summary.toUser) : sharing.filter((id) => id !== sender);
    if ((!isNudge && !sharing.includes(sender)) || recipients.length === 0) return json({ ok: true, notified: 0 });
    if (!isNudge && !(await isNews(admin, kind, sender, summary.id))) return json({ ok: true, notified: 0 });

    const globalColumn = kind === "meal" ? "notify_friend_meals" : "notify_friend_workouts";
    const friendColumn = kind === "meal" ? "meal_notifications" : "workout_notifications";
    const [profileRows, preferenceRows, usernameRows] = await Promise.all([
      admin.from("profiles").select(`id,apns_token,${globalColumn}`).in("id", recipients),
      admin.from("friend_notification_preferences").select(`user_id,muted,${friendColumn}`).in("user_id", recipients).eq("friend_id", sender),
      admin.from("usernames").select("username").eq("user_id", sender),
    ]);
    // Without the preferences, someone who muted this friend would hear from them.
    const preferences = new Map((data(preferenceRows) as unknown as Record<string, unknown>[]).map((row) => [row.user_id, row]));
    const devices = (data(profileRows) as unknown as Record<string, unknown>[]).filter((row) => {
      const preference = preferences.get(row.id);
      return row.apns_token && row[globalColumn] !== false && preference?.muted !== true && preference?.[friendColumn] !== false;
    });
    if (devices.length === 0) return json({ ok: true, notified: 0 });

    // Some accounts have their email address as the display name. Friends must not see it.
    const username = (usernameRows.data as { username?: string }[] | null)?.[0]?.username;
    const display = String(people.find((row) => row.id === sender)?.display_name ?? "").trim();
    const name = username ? `@${username}` : display && !display.includes("@") ? display : "A friend";
    const push = compose(kind, sender, name, summary);

    const token = await apnsToken();
    const statuses = await Promise.all(devices.map(async (row) => {
      const status = await send(row.apns_token as string, push, token);
      if (status === 410) {
        // The app was deleted there. Leave a newer token alone.
        await admin.from("profiles").update({ apns_token: null }).eq("id", row.id as string).eq("apns_token", row.apns_token as string);
      }
      return status;
    }));
    return json({ ok: true, notified: statuses.filter((status) => status === 200).length });
  } catch (error) {
    console.error("notify-friend-activity failed", error instanceof Error ? error.message : (error as { code?: string })?.code);
    return json({ error: "Delivery failed" }, 500);
  }
}
