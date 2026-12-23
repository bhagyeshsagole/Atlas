import { json } from "../_shared/http.ts";
import { apply, database, isSigned, settings } from "../_shared/whoop.ts";

// WHOOP waits about a second for an answer. The event is stored first and applied afterwards.
// An event that fails here is repaired by the next sync from the app.

const KINDS = ["workout.updated", "workout.deleted", "sleep.updated", "sleep.deleted", "recovery.updated", "recovery.deleted"];
type Background = (work: Promise<void>) => void;

export async function handle(request: Request, later: Background): Promise<Response> {
  if (request.method !== "POST") return json({ error: "Use POST" }, 405);
  const at = settings();
  if (!at) return json({ error: "Not set up" }, 503);
  const body = await request.text();
  if (body.length > 10_000) return json({ error: "Too large" }, 413);
  if (!(await isSigned(at.secret, request.headers.get("X-WHOOP-Signature"), request.headers.get("X-WHOOP-Signature-Timestamp"), body))) {
    return json({ error: "Unauthorized" }, 401);
  }

  let event: { user_id?: number; id?: string | number; type?: string; trace_id?: string };
  try {
    event = JSON.parse(body);
  } catch {
    return json({ error: "Send JSON" }, 400);
  }
  const person = String(event.user_id ?? ""), id = String(event.id ?? ""), kind = event.type ?? "", trace = event.trace_id ?? "";
  // A new kind of event isn't an error. Answering with one would only make WHOOP send it again.
  if (!KINDS.includes(kind)) return json({ ok: true });
  if (!/^\d+$/.test(person) || !/^[\w-]{1,64}$/.test(id) || !/^[\w-]{1,128}$/.test(trace)) return json({ error: "Missing fields" }, 400);

  try {
    const [owner] = await (await database(at, "GET", `wearable_connections?provider=eq.whoop&provider_user=eq.${person}&select=user_id`)).json() as { user_id: string }[];
    if (!owner) return json({ ok: true });
    const stored = await database(at, "POST", "wearable_events?on_conflict=provider,trace_id",
      { provider: "whoop", trace_id: trace, kind, item_id: id, provider_user: person }, "resolution=ignore-duplicates,return=representation");
    if (stored.status === 409 || (await stored.json() as unknown[]).length === 0) return json({ ok: true });
    later((async () => {
      try {
        await apply(at, owner.user_id, kind, id);
        await database(at, "PATCH", `wearable_events?provider=eq.whoop&trace_id=eq.${trace}`, { processed_at: new Date().toISOString() });
      } catch (error) {
        console.error("whoop-webhook left an event for the next sync", error instanceof Error ? error.constructor.name : "unknown");
      }
    })());
    return json({ ok: true });
  } catch {
    // WHOOP tries again after an error.
    return json({ error: "Try again" }, 503);
  }
}
