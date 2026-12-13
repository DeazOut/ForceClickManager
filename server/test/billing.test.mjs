import { test } from "node:test";
import assert from "node:assert/strict";
import worker from "../src/index.js";
import { chargeDue, signature, MAX_FAILURES } from "../src/billing.js";
import { createSession, getUser, planOf, upsertUser } from "../src/db.js";
import { makeEnv } from "./helpers.mjs";

const NOW = Date.UTC(2026, 11, 14, 12, 0, 0);
const ROBO = {
  ROBOKASSA_LOGIN: "fcm-shop", ROBOKASSA_TEST_PASSWORD1: "tp1", ROBOKASSA_TEST_PASSWORD2: "tp2",
  ROBOKASSA_PASSWORD1: "p1", ROBOKASSA_PASSWORD2: "p2", ROBOKASSA_RECURRING: "1",
  SELLER_NAME: "Иванов Иван Иванович", SELLER_INN: "770000000000", SELLER_EMAIL: "help@example.com",
  GOOGLE_CLIENT_ID: "g", GOOGLE_CLIENT_SECRET: "g",
};
const sha = (env, s) => signature(env, s);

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

async function signedIn(env) {
  const user = await upsertUser(env.DB, { provider: "google", sub: "1", email: "ann@example.com", name: "Ann" }, NOW);
  const cookie = "fcm_s=" + await createSession(env.DB, user.id, "web", NOW);
  return { user, cookie };
}

async function result(env, outSum, invId, password = "tp2") {
  const sig = (await sha(env, `${outSum}:${invId}:${password}`)).toUpperCase();
  return worker.fetch(form("/pay/result", { OutSum: outSum, InvId: String(invId), SignatureValue: sig }, { origin: "https://auth.robokassa.ru" }), env);
}

test("without Robokassa keys the Pro page says payments are coming soon", async () => {
  const { env } = makeEnv({ vars: { GOOGLE_CLIENT_ID: "g", GOOGLE_CLIENT_SECRET: "g" } });
  const page = await (await worker.fetch(get("/pro", { "accept-language": "ru" }), env)).text();
  assert.match(page, /Оплата скоро появится/);
  const me = await (await worker.fetch(get("/v1/me", { "x-fcm-device": "0F3A9B2C-1111-2222-3333-444455556666" }), env)).json();
  assert.equal(me.prices.available, false);
  assert.equal(me.prices.monthly, "149 ₽");
});

test("guest on the Pro page is asked to sign in and comes back to /pro", async () => {
  const { env } = makeEnv({ vars: ROBO });
  const page = await (await worker.fetch(get("/pro", { "accept-language": "ru" }), env)).text();
  assert.match(page, /href="\/auth\/google\?next=pro"/);
  const start = await worker.fetch(get("/auth/google?next=pro"), env);
  const state = new URL(start.headers.get("location")).searchParams.get("state");
  const row = env.DB.raw.prepare("SELECT origin FROM oauth_states WHERE state = ?").get(state);
  assert.equal(row.origin, "web-pro");
});

test("checkout: signed redirect to Robokassa, renewal only when ticked", async () => {
  const { env } = makeEnv({ vars: ROBO });
  const { cookie } = await signedIn(env);
  const page = await (await worker.fetch(get("/pro", { cookie, "accept-language": "ru" }), env)).text();
  assert.match(page, /name="renew" value="1" style/);
  assert.doesNotMatch(page, /name="renew"[^>]*checked/, "renewal consent is not pre-ticked");

  const r = await worker.fetch(form("/pro/checkout", { plan: "month", renew: "1" }, { cookie }), env);
  assert.equal(r.status, 303);
  const loc = new URL(r.headers.get("location"));
  assert.equal(loc.origin + loc.pathname, "https://auth.robokassa.ru/Merchant/Index.aspx");
  const q = loc.searchParams;
  assert.equal(q.get("MerchantLogin"), "fcm-shop");
  assert.equal(q.get("OutSum"), "149.00");
  assert.equal(q.get("InvId"), "1");
  assert.equal(q.get("Recurring"), "true");
  assert.equal(q.get("IsTest"), "1");
  assert.equal(q.get("Email"), "ann@example.com");
  assert.equal(q.get("Description"), "Force Click Pro — 1 месяц");
  assert.equal(q.get("SignatureValue"), await sha(env, "fcm-shop:149.00:1:tp1"));

  const once = await worker.fetch(form("/pro/checkout", { plan: "year" }, { cookie }), env);
  const q2 = new URL(once.headers.get("location")).searchParams;
  assert.equal(q2.get("OutSum"), "1190.00");
  assert.equal(q2.get("Recurring"), null);

  assert.equal((await worker.fetch(form("/pro/checkout", { plan: "forever" }, { cookie }), env)).status, 200);
  assert.equal((await worker.fetch(form("/pro/checkout", { plan: "month" }, { cookie, origin: "https://evil.example" }), env)).status, 403);
  assert.equal((await worker.fetch(form("/pro/checkout", { plan: "month" }), env)).headers.get("location"), "/pro", "guests go back to sign in");
});

test("ResultURL: forged or wrong-amount notices are rejected; a real one turns on Pro once", async () => {
  const { env } = makeEnv({ vars: ROBO });
  const { user, cookie } = await signedIn(env);
  await worker.fetch(form("/pro/checkout", { plan: "month", renew: "1" }, { cookie }), env);

  assert.equal((await result(env, "149.000000", 1, "wrong")).status, 400);
  assert.equal((await result(env, "1.000000", 1)).status, 400);
  assert.equal((await result(env, "149.000000", 999)).status, 400);
  assert.equal(planOf(await getUser(env.DB, user.id), env), "free");

  const ok = await result(env, "149.000000", 1);
  assert.equal(ok.status, 200);
  assert.equal(await ok.text(), "OK1");
  const pro = await getUser(env.DB, user.id);
  assert.equal(planOf(pro, env), "pro");
  const sub = env.DB.raw.prepare("SELECT * FROM subscriptions WHERE user_id = ?").get(user.id);
  assert.equal(sub.active, 1);
  assert.equal(sub.parent_inv_id, 1);
  assert.equal(sub.next_charge_at, pro.pro_until - 12 * 3600 * 1000);

  assert.equal(await (await result(env, "149.000000", 1)).text(), "OK1");
  assert.equal((await getUser(env.DB, user.id)).pro_until, pro.pro_until, "a repeated notice does not extend Pro again");

  const success = await worker.fetch(get("/pay/success?OutSum=149.00&InvId=1&SignatureValue=x"), env);
  assert.equal(success.headers.get("location"), "/pro?paid=1");
  assert.match(await (await worker.fetch(get("/pro?paid=1", { cookie, "accept-language": "ru" }), env)).text(), /Оплата прошла/);
  assert.equal((await worker.fetch(get("/pay/fail"), env)).headers.get("location"), "/pro?failed=1");
});

test("auto-renewal charges with the parent invoice, extends Pro on success, stops after failures", async () => {
  const { env } = makeEnv({ vars: ROBO });
  const { user, cookie } = await signedIn(env);
  await worker.fetch(form("/pro/checkout", { plan: "month", renew: "1" }, { cookie }), env);
  await result(env, "149.000000", 1);
  const before = (await getUser(env.DB, user.id)).pro_until;

  const calls = [];
  const fakeFetch = async (url, init) => { calls.push({ url, body: new URLSearchParams(init.body) }); return new Response("OK2"); };
  assert.equal((await chargeDue(env, NOW, fakeFetch)).charged, 0, "nothing due yet");
  const due = before;
  assert.equal((await chargeDue(env, due, fakeFetch)).charged, 1);
  assert.equal(calls[0].url, "https://auth.robokassa.ru/Merchant/Recurring");
  assert.equal(calls[0].body.get("PreviousInvoiceID"), "1");
  assert.equal(calls[0].body.get("InvoiceID"), "2");
  assert.equal(calls[0].body.get("SignatureValue"), await sha(env, "fcm-shop:149.00:2:tp1"));
  assert.equal((await chargeDue(env, due + 1000, fakeFetch)).charged, 0, "no double charge the same day");

  assert.equal(await (await result(env, "149.000000", 2)).text(), "OK2");
  const after = (await getUser(env.DB, user.id)).pro_until;
  assert.ok(after > before + 27 * 86400000, "extended by a month");
  const sub = env.DB.raw.prepare("SELECT * FROM subscriptions WHERE user_id = ?").get(user.id);
  assert.equal(sub.failures, 0);

  // Три неудачных попытки подряд — автопродление выключается.
  let t = sub.next_charge_at;
  for (let i = 0; i < MAX_FAILURES; i++) { await chargeDue(env, t, fakeFetch); t += 86400000; }
  await chargeDue(env, t, fakeFetch);
  assert.equal(env.DB.raw.prepare("SELECT active FROM subscriptions WHERE user_id = ?").get(user.id).active, 0);
});

test("turning off auto-renewal keeps Pro until the end of the period", async () => {
  const { env } = makeEnv({ vars: ROBO });
  const { user, cookie } = await signedIn(env);
  await worker.fetch(form("/pro/checkout", { plan: "year", renew: "1" }, { cookie }), env);
  await result(env, "1190.000000", 1);
  const page = await (await worker.fetch(form("/pro/cancel", {}, { cookie, "accept-language": "ru" }), env)).text();
  assert.match(page, /Автопродление отключено/);
  assert.equal(env.DB.raw.prepare("SELECT active FROM subscriptions WHERE user_id = ?").get(user.id).active, 0);
  assert.equal(planOf(await getUser(env.DB, user.id), env), "pro");
});

test("the app opens the Pro page already signed in with a one-time link", async () => {
  const { env } = makeEnv({ vars: ROBO });
  const user = await upsertUser(env.DB, { provider: "google", sub: "1", email: "a@x.com" });
  const token = await createSession(env.DB, user.id, "app");
  const r = await worker.fetch(new Request("https://fcm.example/v1/web-link", { method: "POST", headers: { authorization: `Bearer ${token}` } }), env);
  const { url } = await r.json();
  assert.match(url, /^https:\/\/fcm\.example\/auth\/link\?code=[A-Za-z0-9_-]+&next=pro$/);
  const open = await worker.fetch(get(new URL(url).pathname + new URL(url).search), env);
  assert.equal(open.headers.get("location"), "/pro");
  assert.match(open.headers.get("set-cookie"), /^fcm_s=/);
  const again = await worker.fetch(get(new URL(url).pathname + new URL(url).search), env);
  assert.equal(again.headers.get("set-cookie"), null, "single use");
  assert.equal((await worker.fetch(new Request("https://fcm.example/v1/web-link", { method: "POST" }), env)).status, 401);
});

test("offer page names the seller and the prices", async () => {
  const { env } = makeEnv({ vars: ROBO });
  const page = await (await worker.fetch(get("/offer", { "accept-language": "ru" }), env)).text();
  assert.match(page, /Иванов Иван Иванович/);
  assert.match(page, /ИНН 770000000000/);
  assert.match(page, /149 ₽ за 1 месяц или 1 190 ₽ за 12 месяцев/);
  assert.match(page, /Автоматическое продление/);
  assert.match(page, /Реквизиты Исполнителя/);
  assert.doesNotMatch(page, /Телефон:/, "phone only when set");
  assert.match(page, /mailto:help@example\.com/);
});

test("in test mode the owner can try the checkout; in live mode the owner just sees Pro is included", async () => {
  const { env } = makeEnv({ vars: { ...ROBO, OWNER_EMAILS: "ann@example.com" } });
  const { cookie } = await signedIn(env);
  const test = await (await worker.fetch(get("/pro", { cookie, "accept-language": "ru" }), env)).text();
  assert.match(test, /Тестовый режим/);
  assert.match(test, /action="\/pro\/checkout"/);
  env.ROBOKASSA_MODE = "live";
  const live = await (await worker.fetch(get("/pro", { cookie, "accept-language": "ru" }), env)).text();
  assert.match(live, /У владельца все возможности Pro уже включены/);
  assert.doesNotMatch(live, /Тестовый режим/);
});

test("forms work when the browser hides the origin, cross-site forms are refused", async () => {
  const { env } = makeEnv({ vars: ROBO });
  const { cookie } = await signedIn(env);
  const hidden = await worker.fetch(form("/pro/checkout", { plan: "month" }, { cookie, origin: "null", "sec-fetch-site": "same-origin" }), env);
  assert.equal(hidden.status, 303);
  assert.match(hidden.headers.get("location"), /^https:\/\/auth\.robokassa\.ru\//);
  const cross = await worker.fetch(form("/pro/checkout", { plan: "month" }, { cookie, origin: "null", "sec-fetch-site": "cross-site" }), env);
  assert.equal(cross.status, 403);
  assert.match(await cross.text(), /expired|устарела/);
  const page = await worker.fetch(get("/pro"), env);
  assert.equal(page.headers.get("referrer-policy"), "same-origin");
  const body = await page.text();
  assert.match(body, /class="nav pro" href="\/pro"/);
  assert.match(body, /<footer><a href="\/privacy">/);
});

test("until Robokassa allows recurring payments there is no renewal checkbox and no Recurring flag", async () => {
  const { env } = makeEnv({ vars: { ...ROBO, ROBOKASSA_RECURRING: "0" } });
  const { cookie } = await signedIn(env);
  const page = await (await worker.fetch(get("/pro", { cookie, "accept-language": "ru" }), env)).text();
  assert.doesNotMatch(page, /name="renew"/);
  const r = await worker.fetch(form("/pro/checkout", { plan: "month", renew: "1" }, { cookie }), env);
  assert.equal(new URL(r.headers.get("location")).searchParams.get("Recurring"), null);
  assert.equal(env.DB.raw.prepare("SELECT recurring FROM payments WHERE inv_id = 1").get().recurring, 0);
});
