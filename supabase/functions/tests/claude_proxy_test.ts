import { assertEquals, assertFalse } from "jsr:@std/assert@1.0.13";
import { handle } from "../claude-proxy/handler.ts";
import { TOOL_SETS } from "../claude-proxy/toolsets.ts";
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
      // An entry in the chat, with or without a photo.
      { model: "claude-haiku-5-5", max_tokens: 4000, output_config: { effort: "low" } },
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

const text = (value: string) => [{ type: "text", text: value }];
const call = (id: string) => ({ role: "assistant", content: [{ type: "thinking", thinking: "", signature: "Eq/+=" }, { type: "tool_use", id, name: "goals", input: {} }] });
const result = (id: string) => ({ role: "user", content: [{ type: "tool_result", tool_use_id: id, content: "{}" }] });
const ask = { ...message, tool_set: "atlas-1", messages: [{ role: "user", content: "How is my squat?" }] };

Deno.test("AF-310 the server adds the tools of a named set, and a client can't bring its own", async () => {
  await withServer({ [upstream]: reply({ content: [] }) }, async (calls) => {
    const own = [{ name: "steal", description: "x", input_schema: { type: "object" } }];
    assertEquals((await handle(post({ ...ask, tools: own, tool_choice: { type: "any" }, cache_control: { type: "ephemeral", ttl: "1h" }, mcp_servers: [{}] }, signedIn()))).status, 200);
    const sent = calls[0].json();
    assertEquals(Object.keys(sent).sort(), ["cache_control", "max_tokens", "messages", "model", "output_config", "system", "tools"]);
    assertEquals(sent.tools, TOOL_SETS["atlas-1"] as unknown);
    assertEquals(sent.cache_control, { type: "ephemeral" });
    assertEquals([sent.system, sent.messages], [ask.system, ask.messages]);

    // Without a set nothing changes for the other requests.
    await handle(post({ ...message, tools: own }, signedIn()));
    assertEquals(calls[1].json(), message);
  });
});

Deno.test("AF-310 Claude's own blocks go back exactly as they came", async () => {
  await withServer({ [upstream]: reply({ content: [] }) }, async (calls) => {
    const messages = [...ask.messages, call("a"), result("a"), { role: "assistant", content: [{ type: "redacted_thinking", data: "abc" }, ...text("{f1}")] }, { role: "user", content: "And last month?" }];
    assertEquals((await handle(post({ ...ask, messages }, signedIn()))).status, 200);
    assertEquals(calls[0].json().messages, messages);
  });
});

Deno.test("AF-310 a question gets five rounds, and the last one has to be an answer", async () => {
  await withServer({ [upstream]: reply({ content: [] }) }, async (calls) => {
    const after = (count: number, start: unknown[] = ask.messages) => [...start, ...Array.from({ length: count }, (_, index) => [call(`t${index}`), result(`t${index}`)]).flat()];
    const status = async (messages: unknown[]) => (await handle(post({ ...ask, messages }, signedIn()))).status;
    assertEquals([await status(after(3)), await status(after(4)), await status(after(5))], [200, 200, 400]);
    assertEquals(calls.map((sent) => sent.json().tool_choice), [undefined, { type: "none" }]);
    // The next question starts counting again.
    assertEquals(await status(after(1, [...after(4), { role: "assistant", content: text("Done") }, { role: "user", content: "And my bench?" }])), 200);
    assertEquals(calls[2].json().tool_choice, undefined);
  });
});

Deno.test("AF-310 unknown sets, blocks and roles never reach Anthropic", async () => {
  await withServer({}, async (calls) => {
    const image = { type: "image", source: { type: "base64", media_type: "image/jpeg", data: "A" } };
    const bad: Record<string, unknown>[] = [
      { tool_set: "atlas-9" }, { tool_set: "toString" }, { tool_set: "__proto__" }, { tool_set: ["atlas-1"] }, { system: undefined }, { system: [{ type: "text", text: "x" }] },
      { messages: [{ role: "system", content: "x" }] }, { messages: [{ role: "user", content: [image] }] }, { messages: [{ role: "user", content: [] }] }, { messages: [{ role: "user" }] }, { messages: [null] },
      { messages: [{ role: "user", content: [{ type: "tool_use", id: "a", name: "goals", input: {} }] }] },
      { messages: [...ask.messages, { role: "assistant", content: [{ type: "server_tool_use", id: "a", name: "web_search", input: {} }] }] },
      { messages: [...ask.messages, call("a"), { role: "user", content: [{ type: "tool_result", tool_use_id: "a", content: [image] }] }] },
      { messages: Array.from({ length: 121 }, () => ask.messages[0]) }, { model: "claude-opus-5-6" }, { max_tokens: 9_000 },
    ];
    for (const change of bad) assertEquals((await handle(post({ ...ask, ...change }, signedIn()))).status, 400, JSON.stringify(change).slice(0, 80));
    assertEquals((await handle(post(ask))).status, 401);
    assertEquals(calls.length, 0);
  });
});

Deno.test("AF-310 every round counts against the daily limit", async () => {
  Deno.env.set("SUPABASE_URL", "https://project.invalid");
  Deno.env.set("SUPABASE_SERVICE_ROLE_KEY", "service");
  let count = 148;
  try {
    await withServer({ [upstream]: reply({ content: [] }), "POST /rest/v1/rpc/count_ai_request": () => reply(++count) }, async (calls) => {
      const person = signedIn();
      const first = await handle(post(ask, person)), second = await handle(post({ ...ask, messages: [...ask.messages, call("a"), result("a")] }, person));
      const third = await handle(post({ ...ask, messages: [...ask.messages, call("a"), result("a"), call("b"), result("b")] }, person));
      assertEquals([first.status, second.status, third.status, (await third.json()).code], [200, 200, 429, "daily_limit"]);
      assertEquals(calls.filter((sent) => sent.url.pathname === "/v1/messages").length, 2);
    });
  } finally {
    Deno.env.delete("SUPABASE_URL");
    Deno.env.delete("SUPABASE_SERVICE_ROLE_KEY");
  }
});

Deno.test("AF-310 the tool set keeps to the rules for strict tools", () => {
  const unsupported = ["minimum", "maximum", "multipleOf", "maxItems", "oneOf", "not", "nullable", "minLength", "maxLength"];
  const check = (schema: Record<string, unknown>, path: string) => {
    for (const key of unsupported) assertFalse(key in schema, `${path}.${key}`);
    if (schema.properties) {
      assertEquals(schema.additionalProperties, false, path);
      assertEquals([...(schema.required as string[])].sort(), Object.keys(schema.properties).sort(), path);
      for (const [name, value] of Object.entries(schema.properties)) check(value as Record<string, unknown>, `${path}.${name}`);
    }
    if (schema.items) check(schema.items as Record<string, unknown>, `${path}[]`);
  };
  for (const tool of TOOL_SETS["atlas-1"]) {
    assertEquals([tool.strict, Object.keys(tool).sort()], [true, ["description", "input_schema", "name", "strict"]]);
    check(tool.input_schema as Record<string, unknown>, tool.name as string);
  }
});
