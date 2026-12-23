// Answers every request inside the test. `tools/astra/edge_tests` grants no network access either.
export type Call = { method: string; url: URL; headers: Headers; body: string; json: () => Record<string, unknown> };
type Reply = Response | ((call: Call) => Response | Promise<Response>);

export const ATHLETE = "11111111-1111-4111-8111-111111111111";
export const FRIEND = "22222222-2222-4222-8222-222222222222";
export const OTHER = "33333333-3333-4333-8333-333333333333";

export function reply(body: unknown, status = 200, headers: Record<string, string> = {}): Response {
  return new Response(body === null ? null : JSON.stringify(body), { status, headers: { "Content-Type": "application/json", ...headers } });
}

/** `routes` maps "METHOD path-start" to a reply. A request without one fails the test. */
export async function withServer(routes: Record<string, Reply>, body: (calls: Call[]) => Promise<void>): Promise<void> {
  const original = globalThis.fetch;
  const errors = console.error;
  const calls: Call[] = [];
  const unexpected: string[] = [];
  console.error = () => {};
  globalThis.fetch = async (input: string | URL | Request, init?: RequestInit) => {
    const request = new Request(input, init);
    const text = await request.text();
    const call = { method: request.method, url: new URL(request.url), headers: request.headers, body: text, json: () => JSON.parse(text) };
    calls.push(call);
    const key = Object.keys(routes).filter((route) => `${call.method} ${call.url.pathname}`.startsWith(route)).sort((a, b) => b.length - a.length)[0];
    if (!key) {
      unexpected.push(`${call.method} ${call.url}`);
      return reply({}, 599);
    }
    const route = routes[key];
    return typeof route === "function" ? await route(call) : route.clone();
  };
  try {
    await body(calls);
  } finally {
    globalThis.fetch = original;
    console.error = errors;
  }
  if (unexpected.length) throw new Error(`Unexpected requests: ${unexpected.join(", ")}`);
}

export function token(user: string): string {
  const part = (value: unknown) => btoa(JSON.stringify(value)).replace(/=+$/, "").replace(/\+/g, "-").replace(/\//g, "_");
  return `Bearer ${part({ alg: "HS256" })}.${part({ sub: user })}.signature`;
}

export function post(body: unknown, headers: Record<string, string> = {}): Request {
  return new Request("http://functions.invalid/", {
    method: "POST",
    headers: { "Content-Type": "application/json", ...headers },
    body: typeof body === "string" ? body : JSON.stringify(body),
  });
}
