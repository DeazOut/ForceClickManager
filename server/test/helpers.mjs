// Общие заглушки для тестов: Durable Object Quota в памяти, Workers AI, D1 на node:sqlite.
import { readFileSync } from "node:fs";
import { DatabaseSync } from "node:sqlite";
import { Quota } from "../src/index.js";

export function makeD1() {
  const db = new DatabaseSync(":memory:");
  db.exec(readFileSync(new URL("../schema.sql", import.meta.url), "utf8"));
  const statement = (sql, args = []) => ({
    bind: (...a) => statement(sql, a),
    first: async () => db.prepare(sql).get(...args) ?? null,
    all: async () => ({ results: db.prepare(sql).all(...args) }),
    run: async () => { db.prepare(sql).run(...args); return { success: true }; },
  });
  return { prepare: (sql) => statement(sql), raw: db };
}

export function makeEnv({ ai = () => ({ response: "ok" }), vars = {}, db = true } = {}) {
  const objects = new Map();
  const QUOTA = {
    idFromName: (name) => name,
    get(id) {
      if (!objects.has(id)) {
        const store = new Map();
        objects.set(id, new Quota({ storage: { get: async (k) => store.get(k), put: async (k, v) => { store.set(k, structuredClone(v)); } } }));
      }
      const obj = objects.get(id);
      return { fetch: (url, init) => obj.fetch(new Request(url, init)) };
    },
  };
  const calls = [];
  const AI = { run: async (model, input) => { calls.push({ model, input }); return ai(model, input); } };
  const env = { QUOTA, AI, ...vars };
  if (db) env.DB = makeD1();
  return { env, calls };
}

export const DEVICE = "0F3A9B2C-1111-2222-3333-444455556666";

export function req(body, headers = {}, path = "/v1/answer") {
  return new Request("https://fcm.example" + path, {
    method: "POST",
    headers: { "content-type": "application/json", "x-fcm-device": DEVICE, "cf-connecting-ip": "1.2.3.4", ...headers },
    body: JSON.stringify(body),
  });
}
