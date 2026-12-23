import { assertEquals, assertFalse } from "jsr:@std/assert@1.0.13";
import { handle } from "../claude-proxy/handler.ts";
import { post, reply, token, withServer } from "./stub.ts";

const message = { model: "claude-sonnet-5-6", max_tokens: 1800, output_config: { effort: "low" }, system: "Coach", messages: [{ role: "user", content: "Rice" }] };
const upstream = "POST /v1/messages";
const signedIn = () => ({ Authorization: token(crypto.randomUUID()) });
Deno.env.set("ANTHROPIC_API_KEY", "test-key");

Deno.test("F-560 a valid request reaches Anthropic with the known fields only", async () => {
  await withServer({ [upstream]: reply({ content: [{ text: "Hi" }] }) }, async (calls) => {
    const response = await handle(post({ ...message, tools: [{ type: "web_search_20260318" }], metadata: {} }, signedIn()));
    assertEquals([response.status, await response.json()], [200, { content: [{ text: "Hi" }] }]);
    assertEquals(calls[0].json(), message);
    assertEquals(calls[0].headers.get("x-api-key"), "test-key");
    assertFalse(calls[0].headers.has("authorization"));
  });
});

Deno.test("F-560 every request the app sends is accepted", async () => {
  await withServer({ [upstream]: reply({ content: [] }) }, async () => {
    const requests = [
      { model: "claude-sonnet-5-6", max_tokens: 4096 },
      { model: "claude-haiku-5-5", max_tokens: 2700 },
      // Builds that are already installed.
      { model: "claude-sonnet-4-6", max_tokens: 2400, temperature: 0.2, output_config: undefined },
      { model: "claude-haiku-4-5-20251001", max_tokens: 1200, temperature: 0.1, output_config: undefined },
    ];
    for (const request of requests) {
      const photo = { role: "user", content: [{ type: "image", source: { type: "base64", media_type: "image/jpeg", data: "A".repeat(700_000) } }] };
      assertEquals((await handle(post({ ...message, ...request, messages: [photo] }, signedIn()))).status, 200);
    }
  });
});

Deno.test("F-560 refused requests never reach Anthropic", async () => {
  await withServer({}, async (calls) => {
    const cases: [Request, number][] = [
      [new Request("http://functions.invalid/"), 405],
      [post(message), 401],
      [post(message, { Authorization: "Bearer not-a-token" }), 401],
      [post(message, { Authorization: token("someone") }), 401],
      [post("{", signedIn()), 400],
      [post("[]", signedIn()), 400],
      [post({ ...message, model: "claude-opus-5-6" }, signedIn()), 400],
      [post({ ...message, model: "claude-fable-5-2" }, signedIn()), 400],
      [post({ ...message, max_tokens: 64_000 }, signedIn()), 400],
      [post({ ...message, max_tokens: undefined }, signedIn()), 400],
      [post({ ...message, output_config: { effort: "max" } }, signedIn()), 400],
      [post({ ...message, output_config: { effort: "low", format: {} } }, signedIn()), 400],
      [post({ ...message, output_config: "low" }, signedIn()), 400],
      [post({ ...message, messages: [] }, signedIn()), 400],
      [post({ ...message, system: "x".repeat(2_000_001) }, signedIn()), 413],
    ];
    for (const [request, status] of cases) assertEquals((await handle(request)).status, status);
    assertEquals(calls.length, 0);
  });
});

Deno.test("F-560 upstream failures hide the account and never look like a sign-in problem", async () => {
  const secret = { error: { message: "Your credit balance is too low" } };
  for (const [status, expected] of [[401, 502], [403, 502], [400, 502], [404, 502], [500, 502], [429, 429], [529, 503]]) {
    await withServer({ [upstream]: reply(secret, status, { "retry-after": "7" }) }, async () => {
      const response = await handle(post(message, signedIn()));
      assertEquals(response.status, expected);
      assertEquals(response.headers.get("Retry-After"), status === 429 || status === 529 ? "7" : null);
      assertFalse((await response.text()).includes("credit"));
    });
  }
  await withServer({ [upstream]: () => { throw new TypeError("secret host"); } }, async () => {
    const response = await handle(post(message, signedIn()));
    assertEquals([response.status, await response.json()], [502, { error: "AI is unavailable" }]);
  });
  await withServer({ [upstream]: () => { throw new DOMException("late", "TimeoutError"); } }, async () => {
    assertEquals((await handle(post(message, signedIn()))).status, 504);
  });
});

Deno.test("F-560 one user is limited without affecting another", async () => {
  await withServer({ [upstream]: reply({ content: [] }) }, async (calls) => {
    const user = signedIn();
    for (let count = 0; count < 20; count++) assertEquals((await handle(post(message, user))).status, 200);
    assertEquals((await handle(post(message, user))).status, 429);
    assertEquals((await handle(post(message, signedIn()))).status, 200);
    assertEquals(calls.length, 21);
  });
});

Deno.test("the daily limit stops the request before Anthropic, and an unknown count never does", async () => {
  Deno.env.set("SUPABASE_URL", "http://project.invalid");
  Deno.env.set("SUPABASE_SERVICE_ROLE_KEY", "service");
  Deno.env.set("AI_DAILY_REQUESTS", "3");
  const counter = "POST /rest/v1/rpc/count_ai_request";
  try {
    for (const [count, status, sent] of [[reply(3), 200, 1], [reply(4), 429, 0], [reply({}, 404), 200, 1], [reply({}, 500), 200, 1]] as const) {
      await withServer({ [counter]: count, [upstream]: reply({ content: [] }) }, async (calls) => {
        const response = await handle(post(message, signedIn()));
        assertEquals([response.status, calls.filter(({ url }) => url.pathname === "/v1/messages").length], [status, sent]);
      });
    }
  } finally {
    for (const name of ["SUPABASE_URL", "SUPABASE_SERVICE_ROLE_KEY", "AI_DAILY_REQUESTS"]) Deno.env.delete(name);
  }
});
