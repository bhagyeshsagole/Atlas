import { assertEquals } from "jsr:@std/assert@1.0.13";
import { handle } from "../delete-account/handler.ts";
import { ATHLETE, post, reply, token, withServer } from "./stub.ts";

Deno.env.set("SUPABASE_URL", "http://project.invalid");
Deno.env.set("SUPABASE_SERVICE_ROLE_KEY", "service");
const list = "POST /storage/v1/object/list/avatars";
const remove = "DELETE /storage/v1/object/avatars";
const listStories = "POST /storage/v1/object/list/stories";
const user = `DELETE /auth/v1/admin/users/${ATHLETE}`;
const caller = { Authorization: token(ATHLETE) };

Deno.test("F-561 every photo goes before the caller's account, across pages", async () => {
  let photos = Array.from({ length: 230 }, (_, index) => ({ name: `${index}.jpg` }));
  await withServer({
    [list]: () => reply(photos.slice(0, 100)),
    [remove]: (call) => {
      const names = call.json().prefixes as string[];
      photos = photos.filter(({ name }) => !names.includes(`${ATHLETE}/${name}`));
      return reply(names.map((name) => ({ name })));
    },
    [listStories]: reply([]),
    [user]: reply({}),
  }, async (calls) => {
    const response = await handle(post({ userId: "someone-else" }, caller));
    assertEquals([response.status, await response.json()], [200, { ok: true }]);
    assertEquals(photos.length, 0);
    assertEquals(calls.at(-1)!.url.pathname, `/auth/v1/admin/users/${ATHLETE}`);
    assertEquals(calls.every((call) => call.headers.get("authorization") === "Bearer service"), true);
  });
});

Deno.test("F-561 an account without photos, or a project without the bucket, is deleted", async () => {
  for (const listed of [reply([]), reply({ message: "Bucket not found" }, 400)]) {
    await withServer({ [list]: listed, [listStories]: listed.clone(), [user]: reply({}) }, async () => {
      assertEquals((await handle(post({}, caller))).status, 200);
    });
  }
});

Deno.test("story pictures go too, and the account stays when one can't be removed", async () => {
  const removeStories = "DELETE /storage/v1/object/stories";
  const picture = reply([{ name: "a.png" }]);
  await withServer({ [list]: reply([]), [listStories]: picture, [removeStories]: reply([{}]), [user]: reply({}) }, async (calls) => {
    assertEquals((await handle(post({}, caller))).status, 200);
    const removed = calls.find((call) => call.method === "DELETE" && call.url.pathname.endsWith("/stories"))!;
    assertEquals(removed.json().prefixes, [`${ATHLETE}/a.png`]);
  });
  await withServer({ [list]: reply([]), [listStories]: picture, [removeStories]: reply({}, 500) }, async () => {
    assertEquals((await handle(post({}, caller))).status, 502);
  });
});

Deno.test("F-561 a repeated request succeeds after the account is gone", async () => {
  await withServer({ [list]: reply([]), [listStories]: reply([]), [user]: reply({}, 404) }, async () => {
    assertEquals((await handle(post({}, caller))).status, 200);
  });
});

Deno.test("F-561 the account stays when a photo can't be removed", async () => {
  const photo = reply([{ name: "a.jpg" }]);
  const failures: Parameters<typeof withServer>[0][] = [
    { [list]: reply({}, 500) },
    { [list]: photo, [remove]: reply({}, 500) },
    { [list]: photo, [remove]: reply([]) },
  ];
  for (const routes of failures) {
    await withServer(routes, async () => assertEquals((await handle(post({}, caller))).status, 502));
  }
});

Deno.test("F-561 server details stay out of the reply, and a refused caller changes nothing", async () => {
  await withServer({ [list]: reply([]), [listStories]: reply([]), [user]: reply({ msg: "service key invalid" }, 401) }, async () => {
    const response = await handle(post({}, caller));
    assertEquals([response.status, await response.json()], [502, { error: "Deletion failed. Try again." }]);
  });
  await withServer({}, async (calls) => {
    assertEquals((await handle(post({}))).status, 401);
    assertEquals((await handle(post({}, { Authorization: token("../../other") }))).status, 401);
    assertEquals((await handle(new Request("http://functions.invalid/", { headers: caller }))).status, 405);
    assertEquals(calls.length, 0);
  });
});
