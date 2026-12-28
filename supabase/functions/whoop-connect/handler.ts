import { callerId, json } from "../_shared/http.ts";
import { database, NeedsSignIn, requestTokens, revoke, SCOPES, type Settings, settings, sync, tokenColumns, TryLater, whoop } from "../_shared/whoop.ts";

// Connects a WHOOP account to the caller. The app opens the sign-in page and gets the code back through atlas://whoop.
// It hands the code over here with the caller's own token, so nobody can connect their WHOOP account to someone else.
//
// {"action":"start"} {"action":"finish","code","state","consent"} {"action":"sync","days"} {"action":"allow","ask","assistants"} {"action":"disconnect"}

const SIGN_IN = "https://api.prod.whoop.com/oauth/oauth2/auth";

/** WHOOP lets a new app connect 10 members, then 100, then 1,000. Its docs don't say what the next person sees, so Atlas counts before that. */
async function isFull(at: Settings, user: string): Promise<boolean> {
  const limit = Number(Deno.env.get("WHOOP_MEMBER_LIMIT"));
  if (!Number.isInteger(limit) || limit < 1) return false;
  // Someone who connects again already has a place.
  const others = await (await database(at, "GET", `wearable_connections?provider=eq.whoop&user_id=neq.${user}&select=user_id&limit=${limit}`)).json() as unknown[];
  return others.length >= limit;
}

export async function handle(request: Request): Promise<Response> {
  if (request.method !== "POST") return json({ error: "Use POST" }, 405);
  const user = callerId(request);
  if (!user) return json({ error: "Unauthorized" }, 401);
  const at = settings();
  if (!at) return json({ error: "WHOOP isn't set up yet", code: "needs_setup" }, 503);

  let input: { action?: string; code?: string; state?: string; days?: number; consent?: boolean; ask?: boolean; assistants?: boolean };
  try {
    input = await request.json();
  } catch {
    return json({ error: "Send JSON" }, 400);
  }

  try {
    switch (input?.action) {
      case "start": {
        if (await isFull(at, user)) return json({ full: true });
        await database(at, "DELETE", `wearable_states?user_id=eq.${user}`);
        // WHOOP asks for exactly eight characters.
        const letters = "abcdefghijklmnopqrstuvwxyz234567";
        const state = [...crypto.getRandomValues(new Uint8Array(8))].map((byte) => letters[byte % 32]).join("");
        await database(at, "POST", "wearable_states", { state, user_id: user });
        const query = new URLSearchParams({ client_id: at.client, redirect_uri: at.redirect, response_type: "code", scope: SCOPES, state });
        return json({ url: `${SIGN_IN}?${query}` });
      }
      case "finish": {
        if (!input.code || !/^[a-z2-7]{8}$/.test(input.state ?? "")) return json({ error: "Start again", code: "expired" }, 400);
        // WHOOP's terms let an app keep someone's data only with their own consent. The app asks for it above its button.
        if (input.consent !== true) return json({ error: "Agree to keep your WHOOP days in Atlas first", code: "consent" }, 400);
        const recent = new Date(Date.now() - 600_000).toISOString();
        const used = await database(at, "DELETE", `wearable_states?state=eq.${input.state}&user_id=eq.${user}&created_at=gt.${recent}`, undefined, "return=representation");
        if ((await used.json() as unknown[]).length !== 1) return json({ error: "Start again", code: "expired" }, 400);
        const tokens = await requestTokens(at, { grant_type: "authorization_code", code: input.code, redirect_uri: at.redirect });
        const profile = await whoop<{ user_id: number }>(tokens.access_token, "/v2/user/profile/basic");
        if (!profile?.user_id) throw new TryLater("profile");
        const saved = await database(at, "POST", "wearable_connections?on_conflict=user_id,provider",
          { user_id: user, provider: "whoop", provider_user: String(profile.user_id), connected_at: new Date().toISOString(), scopes: tokens.scope,
            consented_at: new Date().toISOString(), ...tokenColumns(tokens) },
          "resolution=merge-duplicates,return=minimal");
        if (saved.status === 409) return json({ error: "This WHOOP account is connected to another Atlas account", code: "in_use" }, 409);
        return json({ status: "connected" });
      }
      case "sync":
        return json(await sync(at, user, Number.isFinite(input.days) ? Number(input.days) : 7));
      case "allow": {
        const now = new Date().toISOString(), change: Record<string, string | null> = {};
        if (typeof input.ask === "boolean") change.ask_at = input.ask ? now : null;
        if (typeof input.assistants === "boolean") change.assistants_at = input.assistants ? now : null;
        if (!Object.keys(change).length) return json({ error: "Nothing to change" }, 400);
        const changed = await database(at, "PATCH", `wearable_connections?user_id=eq.${user}&provider=eq.whoop`, change, "return=representation");
        return (await changed.json() as unknown[]).length ? json({ status: "saved" }) : json({ error: "WHOOP isn't connected", code: "needs_sign_in" }, 409);
      }
      case "disconnect":
        await revoke(at, user);
        // The database deletes the days and workouts that came through this connection.
        await database(at, "DELETE", `wearable_connections?user_id=eq.${user}&provider=eq.whoop`);
        return json({ status: "disconnected" });
      default:
        return json({ error: "Unknown action" }, 400);
    }
  } catch (error) {
    if (error instanceof NeedsSignIn) {
      // Someone can remove Atlas inside the WHOOP app. The stored token still looks fresh then.
      if (input.action === "sync") await database(at, "PATCH", `wearable_connections?user_id=eq.${user}&provider=eq.whoop`, { status: "needs_sign_in" }).catch(() => {});
      return json({ error: "Connect WHOOP again", code: "needs_sign_in" }, 409);
    }
    console.error("whoop-connect failed", error instanceof TryLater ? error.message : "unknown");
    return json({ error: "WHOOP didn't answer. Try again later.", code: "try_later" }, 502);
  }
}
