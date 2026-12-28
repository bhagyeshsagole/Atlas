import { callerId, json } from "../_shared/http.ts";
import { TOOL_SETS } from "./toolsets.ts";

// Everything the app sends today fits well inside these. A signed-in user could otherwise
// call any model with any size on this project's bill.
const MODELS = /^claude-(sonnet|haiku)-[a-z0-9-]+$/;
// Installed builds still send a temperature to the older models. Newer models take an effort instead and reject a temperature.
const FIELDS = ["model", "max_tokens", "temperature", "output_config", "system", "messages"];
const EFFORTS = ["low", "medium", "high"];
const MAX_OUTPUT_TOKENS = 4096;
const MAX_BODY_BYTES = 2_000_000;
const UPSTREAM_TIMEOUT_MS = 90_000;

// A question to Atlas goes back and forth while the phone runs the tools. Every round is a request and counts against the daily limit.
const MAX_ROUNDS = 5;
const MAX_MESSAGES = 120;
const ASK_BLOCKS: Record<string, string[]> = { user: ["text", "tool_result"], assistant: ["text", "thinking", "redacted_thinking", "tool_use"] };

// Counts only the requests this instance served. It slows down one misbehaving client,
// and is not a limit across every instance.
const WINDOW_MS = 60_000;
const MAX_REQUESTS = 20;
const requests = new Map<string, number[]>();

function isRateLimited(user: string): boolean {
  const now = Date.now();
  for (const [id, times] of requests) {
    const recent = times.filter((time) => now - time < WINDOW_MS);
    if (recent.length) requests.set(id, recent);
    else requests.delete(id);
  }
  const times = requests.get(user) ?? [];
  if (times.length >= MAX_REQUESTS) return true;
  requests.set(user, [...times, now]);
  return false;
}

/** False after the day's last request. An unknown count, such as before the migration ran, never blocks anyone. */
async function hasAllowance(user: string): Promise<boolean> {
  const url = Deno.env.get("SUPABASE_URL"), key = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  const limit = Number(Deno.env.get("AI_DAILY_REQUESTS") || 150);
  if (!url || !key || !(limit > 0)) return true;
  try {
    const counted = await fetch(`${url}/rest/v1/rpc/count_ai_request`, {
      method: "POST",
      headers: { "Content-Type": "application/json", apikey: key, Authorization: `Bearer ${key}` },
      body: JSON.stringify({ person: user }),
      signal: AbortSignal.timeout(3_000),
    });
    const count = await counted.json();
    return !counted.ok || typeof count !== "number" || count <= limit;
  } catch {
    return true;
  }
}

function problem(payload: Record<string, unknown>): string | null {
  if (typeof payload.model !== "string" || !MODELS.test(payload.model)) return "Unsupported model";
  const limit = payload.max_tokens;
  if (!Number.isInteger(limit) || (limit as number) < 1 || (limit as number) > MAX_OUTPUT_TOKENS) return "Unsupported max_tokens";
  const output = payload.output_config;
  // An output_config can hold more than the effort, and the highest efforts cost many times more.
  if (output != null && !EFFORTS.some((effort) => JSON.stringify(output) === JSON.stringify({ effort }))) return "Unsupported output_config";
  if (!Array.isArray(payload.messages) || payload.messages.length === 0) return "Missing messages";
  return payload.tool_set == null ? null : askProblem(payload);
}

type Block = { type?: unknown; tool_use_id?: unknown; content?: unknown };

/** Checks a request that names a tool set. Only what the app builds gets through: text, tool results, and Claude's own blocks. */
function askProblem(payload: Record<string, unknown>): string | null {
  if (typeof payload.tool_set !== "string" || !Object.hasOwn(TOOL_SETS, payload.tool_set)) return "Unknown tool set";
  if (typeof payload.system !== "string") return "Missing instructions";
  const messages = payload.messages as { role?: unknown; content?: unknown }[];
  if (messages.length > MAX_MESSAGES) return "Too many messages";
  for (const message of messages) {
    const allowed = typeof message?.role === "string" && Object.hasOwn(ASK_BLOCKS, message.role) ? ASK_BLOCKS[message.role] : null;
    if (!allowed) return "Unsupported message";
    if (typeof message.content === "string") continue;
    if (!Array.isArray(message.content) || message.content.length === 0) return "Unsupported message";
    for (const block of message.content as Block[]) {
      if (typeof block?.type !== "string" || !allowed.includes(block.type)) return "Unsupported block";
      if (block.type === "tool_result" && (typeof block.tool_use_id !== "string" || typeof block.content !== "string")) return "Unsupported tool result";
    }
  }
  return rounds(messages) >= MAX_ROUNDS ? "Too many rounds" : null;
}

/** The replies since the last message that the person or the app wrote. */
function rounds(messages: { role?: unknown; content?: unknown }[]): number {
  let count = 0;
  for (const message of messages.toReversed()) {
    if (message.role === "assistant") count += 1;
    else if (typeof message.content === "string" || (message.content as Block[]).some((block) => block.type === "text")) break;
  }
  return count;
}

/** The known fields. The tools come from here, and a definition in the request is dropped. */
function upstreamBody(payload: Record<string, unknown>): Record<string, unknown> {
  const body = Object.fromEntries(FIELDS.filter((key) => payload[key] != null).map((key) => [key, payload[key]]));
  if (typeof payload.tool_set !== "string") return body;
  return {
    ...body,
    tools: TOOL_SETS[payload.tool_set],
    // The last round has to be an answer.
    ...(rounds(payload.messages as []) === MAX_ROUNDS - 1 ? { tool_choice: { type: "none" } } : {}),
    // The instructions and tools are the same every time, and so is everything before the newest message.
    cache_control: { type: "ephemeral" },
  };
}

export async function handle(request: Request): Promise<Response> {
  if (request.method !== "POST") return json({ error: "Use POST" }, 405);
  const user = callerId(request);
  if (!user) return json({ error: "Unauthorized" }, 401);
  if (isRateLimited(user)) return json({ error: "Rate limit exceeded" }, 429, { "Retry-After": "60" });

  const apiKey = Deno.env.get("ANTHROPIC_API_KEY");
  if (!apiKey) {
    console.error("claude-proxy has no ANTHROPIC_API_KEY");
    return json({ error: "AI is unavailable" }, 500);
  }

  if (Number(request.headers.get("Content-Length") ?? 0) > MAX_BODY_BYTES) return json({ error: "Request too large" }, 413);
  let payload: Record<string, unknown>;
  try {
    const text = await request.text();
    if (new TextEncoder().encode(text).length > MAX_BODY_BYTES) return json({ error: "Request too large" }, 413);
    const parsed = JSON.parse(text);
    if (typeof parsed !== "object" || parsed === null || Array.isArray(parsed)) throw new TypeError();
    payload = parsed;
  } catch {
    return json({ error: "Invalid JSON" }, 400);
  }
  const reason = problem(payload);
  if (reason) return json({ error: reason }, 400);
  if (!(await hasAllowance(user))) return json({ error: "Daily limit reached", code: "daily_limit" }, 429, { "Retry-After": "3600" });

  let upstream: Response;
  let text: string;
  try {
    upstream = await fetch("https://api.anthropic.com/v1/messages", {
      method: "POST",
      headers: { "Content-Type": "application/json", "x-api-key": apiKey, "anthropic-version": "2023-06-01" },
      body: JSON.stringify(upstreamBody(payload)),
      signal: AbortSignal.timeout(UPSTREAM_TIMEOUT_MS),
    });
    text = await upstream.text();
  } catch (error) {
    const timedOut = error instanceof DOMException && error.name === "TimeoutError";
    console.error("claude-proxy could not reach Anthropic", timedOut ? "timeout" : "network");
    return json({ error: "AI is unavailable" }, timedOut ? 504 : 502);
  }
  if (upstream.ok) return new Response(text, { headers: { "Content-Type": "application/json" } });

  // The body can describe this project's account. The request ID is enough to look it up.
  console.error("claude-proxy upstream error", upstream.status, upstream.headers.get("request-id"));
  if (upstream.status === 429 || upstream.status === 529) {
    const wait = upstream.headers.get("retry-after");
    return json({ error: "AI is busy" }, upstream.status === 429 ? 429 : 503, wait ? { "Retry-After": wait } : {});
  }
  // A 401 or 403 here is about this project's key. Passing it on would sign the athlete's session out and in again.
  return json({ error: "AI is unavailable" }, 502);
}
