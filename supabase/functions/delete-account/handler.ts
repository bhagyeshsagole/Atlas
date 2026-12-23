import { callerId, json } from "../_shared/http.ts";
import { revoke, settings } from "../_shared/whoop.ts";

// Deletes the caller's own auth.users row. Every table that holds their data references it with
// ON DELETE CASCADE (App Review Guideline 5.1.1(v)). Uploaded photos have no such link, so they go first.
//
// The verified subject of the caller's token is the only account this can delete.
// The app asks for Face ID, Touch ID or the passcode before calling (AuthViewModel.deleteAccount).

const PAGE = 100;

export async function handle(request: Request): Promise<Response> {
  if (request.method !== "POST") return json({ error: "Use POST" }, 405);
  const user = callerId(request);
  if (!user) return json({ error: "Unauthorized" }, 401);

  const url = Deno.env.get("SUPABASE_URL");
  const key = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!url || !key) {
    console.error("delete-account has no service role configuration");
    return json({ error: "Deletion is unavailable" }, 500);
  }
  const headers = { "apikey": key, "Authorization": `Bearer ${key}`, "Content-Type": "application/json" };

  try {
    // Stop here if a photo stays behind. The account still exists, so the athlete can try again.
    for (const bucket of ["avatars", "stories"]) {
      if (!(await deleteFiles(bucket, url, headers, user))) return json({ error: "Nothing was deleted. Try again." }, 502);
    }
    const whoop = settings();
    if (whoop) await revoke(whoop, user);

    const deleted = await fetch(`${url}/auth/v1/admin/users/${user}`, { method: "DELETE", headers });
    await deleted.body?.cancel();
    // 404 means an earlier attempt finished but its answer never arrived.
    if (deleted.ok || deleted.status === 404) return json({ ok: true });
    console.error("delete-account could not delete the user", deleted.status);
    return json({ error: "Deletion failed. Try again." }, 502);
  } catch (error) {
    console.error("delete-account failed", error instanceof Error ? error.name : "unknown");
    return json({ error: "Deletion failed. Try again." }, 502);
  }
}

async function deleteFiles(bucket: string, url: string, headers: Record<string, string>, user: string): Promise<boolean> {
  // Each round removes what it listed, so the first page is always the next one.
  for (let round = 0; round < 100; round++) {
    const listed = await fetch(`${url}/storage/v1/object/list/${bucket}`, {
      method: "POST",
      headers,
      body: JSON.stringify({ prefix: user, limit: PAGE, offset: 0 }),
    });
    if (!listed.ok) {
      const missing = (await listed.text()).includes("Bucket not found");
      if (!missing) console.error("delete-account could not list files", bucket, listed.status);
      return missing;
    }
    const names = (await listed.json() as { name?: string }[]).flatMap(({ name }) => name ? [`${user}/${name}`] : []);
    if (names.length === 0) return true;
    const removed = await fetch(`${url}/storage/v1/object/${bucket}`, {
      method: "DELETE",
      headers,
      body: JSON.stringify({ prefixes: names }),
    });
    const count = removed.ok ? (await removed.json() as unknown[]).length : 0;
    if (count === 0) {
      console.error("delete-account could not remove files", bucket, removed.status);
      return false;
    }
    if (names.length < PAGE && count === names.length) return true;
  }
  return false;
}
