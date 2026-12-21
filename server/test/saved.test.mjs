import { test } from "node:test";
import assert from "node:assert/strict";
import worker from "../src/index.js";
import { createSession, deleteUser, upsertUser } from "../src/db.js";
import { makeEnv } from "./helpers.mjs";

async function signedIn(env, sub = "1") {
  const user = await upsertUser(env.DB, { provider: "google", sub, email: `u${sub}@x.com` });
  const token = await createSession(env.DB, user.id, "app");
  const call = async (method, path, body) => {
    const r = await worker.fetch(new Request("https://fcm.example" + path, {
      method, headers: { authorization: `Bearer ${token}`, "content-type": "application/json" },
      body: body === undefined ? undefined : JSON.stringify(body),
    }), env);
    return { status: r.status, json: await r.json() };
  };
  return { user, call };
}

test("saved words need a signed-in user", async () => {
  const { env } = makeEnv();
  const r = await worker.fetch(new Request("https://fcm.example/v1/saved"), env);
  assert.equal(r.status, 401);
  const bad = await worker.fetch(new Request("https://fcm.example/v1/saved", { headers: { authorization: "Bearer not-a-real-token-xxxxxxxxxxxx" } }), env);
  assert.equal(bad.status, 401);
});

test("save, dedupe, note, move between folders, delete folder keeps words", async () => {
  const { env } = makeEnv();
  const { call } = await signedIn(env);
  const a = await call("POST", "/v1/saved", { text: " serendipity ", answer: "счастливая случайность", sentence: "Pure serendipity.", app: "Books" });
  assert.equal(a.status, 200);
  assert.equal(a.json.word.text, "serendipity");
  assert.equal(a.json.word.folderId, null);
  const again = await call("POST", "/v1/saved", { text: "Serendipity" });
  assert.equal(again.json.word.id, a.json.word.id, "no duplicate in the same folder");

  const f = await call("POST", "/v1/folders", { name: "Английский" });
  assert.equal(f.json.folder.name, "Английский");
  const moved = await call("PATCH", `/v1/saved/${a.json.word.id}`, { folderId: f.json.folder.id, note: "встретил в книге" });
  assert.equal(moved.json.word.folderId, f.json.folder.id);
  assert.equal(moved.json.word.note, "встретил в книге");
  const renamed = await call("PATCH", `/v1/folders/${f.json.folder.id}`, { name: "English" });
  assert.equal(renamed.json.folder.name, "English");

  const list = await call("GET", "/v1/saved");
  assert.equal(list.json.folders.length, 1);
  assert.equal(list.json.words.length, 1);
  assert.equal(list.json.words[0].answer, "счастливая случайность");

  assert.equal((await call("DELETE", `/v1/folders/${f.json.folder.id}`)).status, 200);
  const after = await call("GET", "/v1/saved");
  assert.equal(after.json.folders.length, 0);
  assert.equal(after.json.words[0].folderId, null, "words go back to «Saved»");

  assert.equal((await call("DELETE", `/v1/saved/${a.json.word.id}`)).status, 200);
  assert.equal((await call("GET", "/v1/saved")).json.words.length, 0);
});

test("users cannot touch each other's words and folders; bad input is rejected", async () => {
  const { env } = makeEnv();
  const ann = await signedIn(env, "ann");
  const bob = await signedIn(env, "bob");
  const w = (await ann.call("POST", "/v1/saved", { text: "hygge" })).json.word;
  const f = (await ann.call("POST", "/v1/folders", { name: "Ann" })).json.folder;
  assert.equal((await bob.call("PATCH", `/v1/saved/${w.id}`, { note: "x" })).status, 404);
  assert.equal((await bob.call("DELETE", `/v1/saved/${w.id}`)).status, 404);
  assert.equal((await bob.call("POST", "/v1/saved", { text: "x", folderId: f.id })).status, 404);
  assert.equal((await bob.call("DELETE", `/v1/folders/${f.id}`)).status, 404);
  assert.equal((await bob.call("GET", "/v1/saved")).json.words.length, 0);
  assert.equal((await ann.call("POST", "/v1/saved", { text: "   " })).status, 400);
  assert.equal((await ann.call("POST", "/v1/folders", { name: "" })).status, 400);
  const long = (await ann.call("POST", "/v1/saved", { text: "a".repeat(900), note: "n".repeat(9000) })).json.word;
  assert.equal(long.text.length, 500);
  assert.equal(long.note.length, 4000);
});

test("deleting the account deletes saved words and folders", async () => {
  const { env } = makeEnv();
  const { user, call } = await signedIn(env);
  await call("POST", "/v1/folders", { name: "A" });
  await call("POST", "/v1/saved", { text: "word" });
  await deleteUser(env.DB, user.id);
  assert.equal(env.DB.raw.prepare("SELECT COUNT(*) AS n FROM saved_words").get().n, 0);
  assert.equal(env.DB.raw.prepare("SELECT COUNT(*) AS n FROM folders").get().n, 0);
});
