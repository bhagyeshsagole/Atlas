import { callerId, json } from "../_shared/http.ts";
import { database, NeedsSignIn, requestTokens, revoke, SCOPES, settings, sync, tokenColumns, TryLater, whoop } from "../_shared/whoop.ts";

// Connects a WHOOP account to the caller. The app opens the sign-in page and gets the code back through atlas://whoop.
// It hands the code over here with the caller's own token, so nobody can connect their WHOOP account to someone else.
//
// {"action":"start"} {"action":"finish","code","state"} {"action":"sync","days"} {"action":"disconnect"}

const SIGN_IN = "https://api.prod.whoop.com/oauth/oauth2/auth";

export async function handle(request: Request): Promise<Response> {
  if (request.method !== "POST") return json({ error: "Use POST" }, 405);
  const user = callerId(request);
  if (!user) return json({ error: "Unauthorized" }, 401);
  const at = settings();
  if (!at) return json({ error: "WHOOP isn't set up yet", code: "needs_setup" }, 503);

  let input: { action?: string; code?: string; state?: string; days?: number };
  try {
    input = await request.json();
  } catch {
    return json({ error: "Send JSON" }, 400);
  }

  try {
    switch (input?.action) {
      case "start": {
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
        const recent = new Date(Date.now() - 600_000).toISOString();
        const used = await database(at, "DELETE", `wearable_states?state=eq.${input.state}&user_id=eq.${user}&created_at=gt.${recent}`, undefined, "return=representation");
        if ((await used.json() as unknown[]).length !== 1) return json({ error: "Start again", code: "expired" }, 400);
        const tokens = await requestTokens(at, { grant_type: "authorization_code", code: input.code, redirect_uri: at.redirect });
        const profile = await whoop<{ user_id: number }>(tokens.access_token, "/v2/user/profile/basic");
        if (!profile?.user_id) throw new TryLater("profile");
        const saved = await database(at, "POST", "wearable_connections?on_conflict=user_id,provider",
          { user_id: user, provider: "whoop", provider_user: String(profile.user_id), connected_at: new Date().toISOString(), ...tokenColumns(tokens) },
          "resolution=merge-duplicates,return=minimal");
        if (saved.status === 409) return json({ error: "This WHOOP account is connected to another Atlas account", code: "in_use" }, 409);
        return json({ status: "connected" });
      }
      case "sync":
        return json(await sync(at, user, Number.isFinite(input.days) ? Number(input.days) : 7));
      case "disconnect":
        await revoke(at, user);
        // The days stay unless the athlete deletes them, because their own history uses them.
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
