// The native app is the only caller, so no cross-origin access is allowed.
export function json(body: unknown, status = 200, headers: Record<string, string> = {}): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...headers, "Content-Type": "application/json" },
  });
}

// verify_jwt = true (supabase/config.toml) checks the signature before this code runs.
// A missing or malformed subject means that setting changed, so refuse the call.
export function callerId(request: Request): string | null {
  const parts = request.headers.get("Authorization")?.match(/^Bearer (.+)$/)?.[1].split(".");
  if (parts?.length !== 3) return null;
  try {
    const { sub } = JSON.parse(atob(parts[1].replace(/-/g, "+").replace(/_/g, "/")));
    return typeof sub === "string" && /^[0-9a-f-]{36}$/i.test(sub) ? sub.toLowerCase() : null;
  } catch {
    return null;
  }
}
