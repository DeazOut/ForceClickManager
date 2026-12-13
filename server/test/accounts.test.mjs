import { test } from "node:test";
import assert from "node:assert/strict";
import worker from "../src/index.js";
import { limitsFor, canSummarize } from "../src/plans.js";
import {
  consumeAuthCode, createAuthCode, createSession, findUsersByEmail, grantPro, planOf, sha256, upsertUser, userForToken,
} from "../src/db.js";
import { makeD1, makeEnv, req, DEVICE } from "./helpers.mjs";

const OAUTH = {
  GOOGLE_CLIENT_ID: "gid", GOOGLE_CLIENT_SECRET: "gsecret", YANDEX_CLIENT_ID: "yid", YANDEX_CLIENT_SECRET: "ysecret",
  OWNER_EMAILS: "Owner@Example.com, boss@ya.ru",
};
const NOW = Date.UTC(2026, 11, 13, 12, 0, 0);

// RFC 7636, приложение B.
const VERIFIER = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk";
const CHALLENGE = "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM";

function get(path, headers = {}) {
  return new Request("https://fcm.example" + path, { headers });
}
function form(path, fields, headers = {}) {
  return new Request("https://fcm.example" + path, {
    method: "POST",
    headers: { "content-type": "application/x-www-form-urlencoded", origin: "https://fcm.example", ...headers },
    body: new URLSearchParams(fields),
  });
}

/** Подменяет fetch провайдеров Google/Яндекс. */
async function withProviders(profile, fn) {
  const real = globalThis.fetch;
  globalThis.fetch = async (url, init) => {
    const u = String(url);
    if (u === "https://oauth2.googleapis.com/token" || u === "https://oauth.yandex.ru/token") {
      const body = new URLSearchParams(init.body);
      assert.equal(body.get("code"), "provider-code");
      return Response.json({ access_token: "at" });
    }
    if (u.startsWith("https://openidconnect.googleapis.com/")) return Response.json(profile.google);
    if (u.startsWith("https://login.yandex.ru/")) return Response.json(profile.yandex);
    throw new Error("unexpected fetch " + u);
  };
  try { return await fn(); } finally { globalThis.fetch = real; }
}

/** Полный вход из приложения: /auth/<p>?app=1 → провайдер → страница с кодом. Возвращает код. */
async function appLogin(env, provider = "google") {
  const start = await worker.fetch(get(`/auth/${provider}?app=1&challenge=${CHALLENGE}`), env);
  assert.equal(start.status, 302);
  const loc = new URL(start.headers.get("location"));
  assert.equal(loc.searchParams.get("redirect_uri"), `https://fcm.example/auth/callback/${provider}`);
  const state = loc.searchParams.get("state");
  const done = await worker.fetch(get(`/auth/callback/${provider}?code=provider-code&state=${state}`), env);
  assert.equal(done.status, 200);
  const page = await done.text();
  const m = page.match(/forceclickmanager:\/\/auth\?code=([A-Za-z0-9_-]+)/);
  assert.ok(m, "page links back to the app");
  return m[1];
}

async function exchange(env, code, verifier = VERIFIER) {
  return worker.fetch(req({ code, verifier }, {}, "/v1/auth/token"), env);
}

test("limits per plan", () => {
  assert.deepEqual(limitsFor("guest"), { ai: 35, currency: 5 });
  assert.deepEqual(limitsFor("free"), { ai: 50, currency: 15 });
  assert.deepEqual(limitsFor("pro"), { ai: 500, currency: 9999 });
  assert.deepEqual(limitsFor("owner"), { ai: 9999, currency: 9999 });
  assert.equal(canSummarize("free"), false);
  assert.equal(canSummarize("pro"), true);
});

test("users: same provider account is one user; plans; expired Pro is free; owner by email", async () => {
  const db = makeD1();
  const a = await upsertUser(db, { provider: "google", sub: "1", email: "a@x.com", name: "A" }, NOW);
  const b = await upsertUser(db, { provider: "google", sub: "1", email: "a@x.com", name: "A2" }, NOW + 1);
  assert.equal(a.id, b.id);
  assert.equal((await findUsersByEmail(db, "A@X.com")).length, 1);
  assert.equal(planOf(null, {}, NOW), "guest");
  assert.equal(planOf(a, {}, NOW), "free");
  const pro = await grantPro(db, a.id, 1, NOW);
  assert.equal(planOf(pro, {}, NOW), "pro");
  assert.equal(planOf(pro, {}, Date.UTC(2027, 0, 14)), "free", "expired Pro falls back to free");
  const longer = await grantPro(db, a.id, 12, NOW);
  assert.equal(new Date(longer.pro_until).toISOString().slice(0, 10), "2028-01-13", "grant extends the current term");
  assert.equal(planOf(await grantPro(db, a.id, 0, NOW), {}, NOW), "free");
  const owner = await upsertUser(db, { provider: "yandex", sub: "9", email: "owner@example.com" }, NOW);
  assert.equal(planOf(owner, OAUTH, NOW), "owner");
});

test("sessions store only hashes; unknown, deleted and expired web sessions are guests", async () => {
  const db = makeD1();
  const u = await upsertUser(db, { provider: "google", sub: "1", email: "a@x.com" }, NOW);
  const token = await createSession(db, u.id, "app", NOW);
  const rows = db.raw.prepare("SELECT token_hash FROM sessions").all();
  assert.equal(rows[0].token_hash, await sha256(token));
  assert.notEqual(rows[0].token_hash, token);
  assert.equal((await userForToken(db, token, NOW)).id, u.id);
  assert.equal(await userForToken(db, "nonexistent-token-xxxxxxxxxxxx", NOW), null);
  const web = await createSession(db, u.id, "web", NOW);
  assert.equal(await userForToken(db, web, NOW + 31 * 86400000), null);
  assert.ok(await userForToken(db, token, NOW + 365 * 86400000), "app sessions do not expire");
});

test("auth codes work once and only with the right verifier", async () => {
  const db = makeD1();
  const u = await upsertUser(db, { provider: "google", sub: "1" }, NOW);
  const code = await createAuthCode(db, u.id, CHALLENGE, NOW);
  assert.equal(await consumeAuthCode(db, code, "wrong-verifier", NOW), null);
  const code2 = await createAuthCode(db, u.id, CHALLENGE, NOW);
  assert.equal(await consumeAuthCode(db, code2, VERIFIER, NOW + 6 * 60000), null, "expired");
  const code3 = await createAuthCode(db, u.id, CHALLENGE, NOW);
  assert.equal(await consumeAuthCode(db, code3, VERIFIER, NOW), u.id);
  assert.equal(await consumeAuthCode(db, code3, VERIFIER, NOW), null, "second use");
});

test("app sign-in with Google: code → token → /v1/me shows a free account", async () => {
  const { env } = makeEnv({ vars: OAUTH });
  await withProviders({ google: { sub: "g-1", email: "ann@gmail.com", email_verified: true, name: "Ann" } }, async () => {
    const code = await appLogin(env, "google");
    const bad = await exchange(env, code, "x".repeat(43));
    assert.equal(bad.status, 400, "wrong verifier");
    const code2 = await appLogin(env, "google");
    const ok = await exchange(env, code2);
    assert.equal(ok.status, 200);
    const { token } = await ok.json();
    assert.equal((await exchange(env, code2)).status, 400, "code is single-use");

    const me = await (await worker.fetch(get("/v1/me", { authorization: `Bearer ${token}`, "x-fcm-device": DEVICE }), env)).json();
    assert.equal(me.plan, "free");
    assert.equal(me.signedIn, true);
    assert.equal(me.email, "ann@gmail.com");
    assert.deepEqual(me.limits, { ai: 50, currency: 15 });

    // Выход — снова гость.
    await worker.fetch(req({}, { authorization: `Bearer ${token}` }, "/v1/logout"), env);
    const after = await (await worker.fetch(get("/v1/me", { authorization: `Bearer ${token}`, "x-fcm-device": DEVICE }), env)).json();
    assert.equal(after.plan, "guest");
  });
});

test("Yandex sign-in from the web sets a cookie and opens the cabinet", async () => {
  const { env } = makeEnv({ vars: OAUTH });
  await withProviders({ yandex: { id: "y-7", default_email: "boss@ya.ru", real_name: "Босс" } }, async () => {
    const start = await worker.fetch(get("/auth/yandex"), env);
    const state = new URL(start.headers.get("location")).searchParams.get("state");
    const done = await worker.fetch(get(`/auth/callback/yandex?code=provider-code&state=${state}`), env);
    assert.equal(done.status, 303);
    assert.equal(done.headers.get("location"), "/account");
    const cookie = done.headers.get("set-cookie");
    assert.match(cookie, /^fcm_s=[A-Za-z0-9_-]+; .*HttpOnly; Secure; SameSite=Lax/);
    const page = await (await worker.fetch(get("/account", { cookie: cookie.split(";")[0], "accept-language": "ru-RU" }), env)).text();
    assert.match(page, /boss@ya\.ru/);
    assert.match(page, /Владелец/);
    assert.match(page, /Администрирование/);
  });
});

test("callback with a reused or unknown state fails safely", async () => {
  const { env } = makeEnv({ vars: OAUTH });
  const r = await worker.fetch(get("/auth/callback/google?code=provider-code&state=forged"), env);
  assert.equal(r.status, 400);
  assert.match(await r.text(), /expired|устарела/);
  const denied = await worker.fetch(get("/auth/callback/google?error=access_denied&state=forged"), env);
  assert.equal(denied.status, 400);
});

test("sign-in is unavailable until the keys are set", async () => {
  const { env } = makeEnv();
  assert.equal((await worker.fetch(get("/auth/google?app=1&challenge=" + CHALLENGE), env)).status, 503);
  const me = await (await worker.fetch(get("/v1/me", { "x-fcm-device": DEVICE }), env)).json();
  assert.deepEqual(me.providers, { google: false, yandex: false });
  assert.match(await (await worker.fetch(get("/account"), env)).text(), /not set up yet/);
});

test("guests: currency 5 a day, then 429; signed-in users get 15", async () => {
  const { env } = makeEnv({ vars: OAUTH });
  for (let i = 0; i < 5; i++) {
    const r = await worker.fetch(req({ feature: "currency" }, {}, "/v1/use"), env);
    assert.equal(r.status, 200);
    assert.equal((await r.json()).remaining, 4 - i);
  }
  const over = await worker.fetch(req({ feature: "currency" }, {}, "/v1/use"), env);
  assert.equal(over.status, 429);
  assert.deepEqual(await over.json(), { error: "daily_limit", limit: 5, plan: "guest" });

  const u = await upsertUser(env.DB, { provider: "google", sub: "1", email: "a@x.com" });
  const token = await createSession(env.DB, u.id, "app");
  const r = await worker.fetch(req({ feature: "currency" }, { authorization: `Bearer ${token}` }, "/v1/use"), env);
  assert.deepEqual(await r.json(), { ok: true, remaining: 14, limit: 15, plan: "free" });
  assert.equal((await worker.fetch(req({ feature: "nope" }, {}, "/v1/use"), env)).status, 400);
});

test("page summaries need Pro; Pro and owner get them", async () => {
  const { env } = makeEnv({ vars: OAUTH });
  const u = await upsertUser(env.DB, { provider: "google", sub: "1", email: "a@x.com" });
  const token = await createSession(env.DB, u.id, "app");
  const auth = { authorization: `Bearer ${token}` };
  const r = await worker.fetch(req({ task: "summary", text: "page" }, auth), env);
  assert.equal(r.status, 403);
  assert.equal((await r.json()).error, "pro_required");
  await grantPro(env.DB, u.id, 1);
  const ok = await worker.fetch(req({ task: "summary", text: "page" }, auth), env);
  assert.equal(ok.status, 200);
  assert.equal((await ok.json()).plan, "pro");
});

test("admin: owner only, grants Pro by email; forms need same origin", async () => {
  const { env } = makeEnv({ vars: OAUTH });
  const owner = await upsertUser(env.DB, { provider: "google", sub: "o", email: "owner@example.com" });
  const user = await upsertUser(env.DB, { provider: "google", sub: "u", email: "fan@x.com" });
  const ownerCookie = "fcm_s=" + await createSession(env.DB, owner.id, "web");
  const userCookie = "fcm_s=" + await createSession(env.DB, user.id, "web");

  assert.equal((await worker.fetch(get("/admin", { cookie: userCookie }), env)).status, 403);
  assert.equal((await worker.fetch(get("/admin"), env)).status, 403);
  const page = await worker.fetch(get("/admin", { cookie: ownerCookie }), env);
  assert.equal(page.status, 200);
  assert.match(await page.text(), /Users<\/span><b>2/);

  const evil = await worker.fetch(form("/admin/grant", { email: "fan@x.com", months: "12" }, { cookie: ownerCookie, origin: "https://evil.example" }), env);
  assert.equal(evil.status, 403);
  const granted = await worker.fetch(form("/admin/grant", { email: "FAN@x.com", months: "12" }, { cookie: ownerCookie }), env);
  assert.match(await granted.text(), /Done: FAN@x\.com/);
  assert.equal(planOf(await env.DB.prepare("SELECT * FROM users WHERE id = ?").bind(user.id).first(), env), "pro");
  const missing = await worker.fetch(form("/admin/grant", { email: "nobody@x.com", months: "1" }, { cookie: ownerCookie }), env);
  assert.match(await missing.text(), /No user with this email/);
});

test("cabinet: guest sees sign-in, user sees usage and prices, delete removes the account", async () => {
  const { env } = makeEnv({ vars: OAUTH });
  const guest = await (await worker.fetch(get("/account", { "accept-language": "en-US" }), env)).text();
  assert.match(guest, /href="\/auth\/google"/);
  assert.match(guest, /href="\/auth\/yandex"/);

  const u = await upsertUser(env.DB, { provider: "google", sub: "1", email: "a@x.com", name: "<b>Ann</b>" });
  const token = await createSession(env.DB, u.id, "app");
  await worker.fetch(req({ text: "word" }, { authorization: `Bearer ${token}` }), env);
  const cookie = "fcm_s=" + await createSession(env.DB, u.id, "web");
  const page = await (await worker.fetch(get("/account", { cookie, "accept-language": "ru" }), env)).text();
  assert.match(page, /&lt;b&gt;Ann&lt;\/b&gt;/, "name is escaped");
  assert.match(page, /Ответы нейросети<\/span><span>1 \/ 50/);
  assert.match(page, /149 ₽/);
  assert.match(page, /1 190 ₽/);
  assert.match(page, /Оплата скоро/);

  const del = await worker.fetch(form("/account/delete", {}, { cookie }), env);
  assert.equal(del.status, 200);
  assert.equal(await userForToken(env.DB, token), null);
  assert.equal((await findUsersByEmail(env.DB, "a@x.com")).length, 0);
});

test("privacy page, home page and 404", async () => {
  const { env } = makeEnv();
  assert.match(await (await worker.fetch(get("/", { accept: "text/html" }), env)).text(), /releases\/latest/);
  assert.deepEqual(await (await worker.fetch(get("/"), env)).json(), { service: "Force Click Cloud", ok: true });
  const p = await worker.fetch(get("/privacy", { "accept-language": "en" }), env);
  assert.match(await p.text(), /not stored or logged/);
  assert.equal((await worker.fetch(get("/nope"), env)).status, 404);
});

test("without the accounts database everyone is a guest and answers still work", async () => {
  const { env } = makeEnv({ db: false });
  const r = await worker.fetch(req({ text: "w" }, { authorization: "Bearer some-old-token-xxxxxxxxxxxxxxxx" }), env);
  assert.equal(r.status, 200);
  assert.equal((await r.json()).plan, "guest");
});
