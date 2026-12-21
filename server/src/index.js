// Force Click Cloud — сервер ответов, аккаунтов и лимитов для Force Click Manager на Cloudflare Workers.
//
// POST /v1/answer   { task, text, context?, language } + X-FCM-Device [+ Authorization: Bearer <token>]
//   → 200 { answer, remaining, limit, plan }
//   → 429 { error: "daily_limit" | "too_fast" | "service_limit", limit, plan } · 403 { error: "pro_required" }
// POST /v1/use      { feature: "currency" } → 200 { ok, remaining, limit, plan } | 429
// GET  /v1/me       → { plan, signedIn, email, name, proUntil, limits, used, prices, cabinet }
// POST /v1/auth/token { code, verifier } → { token } · POST /v1/logout
// Сайт: /account, /admin, /privacy, /auth/<google|yandex>, /auth/callback/<provider>
//
// Модель работает в Workers AI (без внешних ключей). Тексты пользователей нигде не сохраняются и не пишутся в журналы.

import { buildMessages, cleanAnswer, validate } from "./prompt.js";
import { canSummarize, limitsFor, PRICES, UNLIMITED } from "./plans.js";
import { billingMode, recurringEnabled, cancelSubscription, chargeDue, createCheckout, handleResult, isBillingConfigured, paymentStatus, subscriptionOf } from "./billing.js";
import { consumeAuthCode, consumeWebLink, createSession, createWebLink, deleteSession, deleteUser, findUsersByEmail, grantPro, planOf, stats, userForToken } from "./db.js";
import { finishAuth, isConfigured, startAuth } from "./auth.js";
import { createFolder, deleteFolder, deleteWord, listSaved, renameFolder, SavedError, saveWord, updateWord } from "./saved.js";
import {
  accountPage, adminMessage, adminPage, cookieToken, deletedPage, errorPage, forbiddenPage, langOf, loginDonePage,
  notConfiguredPage, privacyPage, homePage, staleFormPage, offerPage, proMessage, proPage, setContact, sessionCookie, clearCookie,
} from "./pages.js";

const JSON_HEADERS = { "content-type": "application/json; charset=utf-8", "cache-control": "no-store" };

function json(status, body) {
  return new Response(JSON.stringify(body), { status, headers: JSON_HEADERS });
}

function num(v, d) {
  const n = parseInt(v, 10);
  return Number.isFinite(n) && n > 0 ? n : d;
}

const DEVICE_RE = /^[A-Za-z0-9-]{16,64}$/;

// MARK: - Лимиты

/** Счётчики одного ключа (устройство, аккаунт или IP): по имени за сутки (UTC) и общий за текущую минуту. */
export class Quota {
  constructor(state) {
    this.storage = state.storage;
  }

  async fetch(request) {
    const { op = "take", counter = "ai", daily = 0, perMinute = 0, now } = await request.json();
    const t = typeof now === "number" ? now : Date.now();
    const day = new Date(t).toISOString().slice(0, 10);
    const minute = Math.floor(t / 60000);
    const s = (await this.storage.get("s")) || {};
    if (!s.c) s.c = {};
    if (typeof s.n === "number") { s.c.ai = s.n; delete s.n; } // формат до счётчиков по имени
    if (s.day !== day) { s.day = day; s.c = {}; }
    if (s.minute !== minute) { s.minute = minute; s.m = 0; }
    if (op === "peek") return Response.json({ used: s.c });
    const used = s.c[counter] || 0;
    if (used >= daily) return Response.json({ ok: false, reason: "daily_limit", remaining: 0, used });
    if (perMinute > 0 && (s.m || 0) >= perMinute) return Response.json({ ok: false, reason: "too_fast", remaining: daily - used, used });
    s.c[counter] = used + 1;
    s.m = (s.m || 0) + 1;
    await this.storage.put("s", s);
    return Response.json({ ok: true, remaining: daily - used - 1, used: used + 1 });
  }
}

async function quotaCall(env, key, body) {
  const stub = env.QUOTA.get(env.QUOTA.idFromName(key));
  const r = await stub.fetch("https://quota/", { method: "POST", body: JSON.stringify(body) });
  return r.json();
}

export function take(env, key, counter, daily, perMinute, now) {
  return quotaCall(env, key, { op: "take", counter, daily, perMinute, now });
}

export async function peek(env, key, now) {
  return (await quotaCall(env, key, { op: "peek", now })).used || {};
}

// MARK: - Кто спрашивает

function bearer(request) {
  const m = (request.headers.get("authorization") || "").match(/^Bearer\s+([A-Za-z0-9_-]{20,200})$/);
  return m ? m[1] : null;
}

/** { user, plan, key } — key для счётчиков: u:<id> для вошедших, d:<устройство> для гостей. */
async function identify(request, env, now) {
  let user = null;
  try { user = await userForToken(env.DB, bearer(request), now); } catch { user = null; }
  const plan = planOf(user, env, now);
  const device = request.headers.get("x-fcm-device") || "";
  return { user, plan, key: user ? "u:" + user.id : DEVICE_RE.test(device) ? "d:" + device : null };
}

/** Общий счётчик для админки; не тормозит ответ. */
function countGlobal(env, ctx, counter, now) {
  const p = take(env, "g:stats", counter, 1e9, 0, now).catch(() => {});
  if (ctx && ctx.waitUntil) ctx.waitUntil(p);
}

// MARK: - Модель

class ServiceLimit extends Error {}

function withTimeout(promise, ms) {
  let timer;
  return Promise.race([
    promise,
    new Promise((_, reject) => { timer = setTimeout(() => reject(new Error("timeout")), ms); }),
  ]).finally(() => clearTimeout(timer));
}

function extract(result) {
  if (!result) return "";
  const choice = result.choices && result.choices[0];
  const content = choice && choice.message && choice.message.content;
  return cleanAnswer(typeof content === "string" ? content : result.response);
}

function isQuotaError(e) {
  const m = String((e && e.message) || e);
  return /neuron|4006|daily free allocation|quota|exceeded/i.test(m);
}

// Модели по очереди с «подстраховкой»: если текущая молчит дольше HEDGE_MS,
// параллельно запускается следующая, и берётся первый готовый ответ.
// Ошибка модели сразу запускает следующую; общий предел — TIMEOUT_MS.
function askWorkersAI(env, messages, maxTokens) {
  const models = String(env.MODELS || "@cf/google/gemma-4-26b-a4b-it,@cf/zai-org/glm-4.7-flash,@cf/meta/llama-3.2-3b-instruct")
    .split(",").map((s) => s.trim()).filter(Boolean);
  const hedgeMs = num(env.HEDGE_MS, 3500);
  const deadlineMs = num(env.TIMEOUT_MS, 12000);
  return new Promise((resolve, reject) => {
    let next = 0, running = 0, done = false, quotaHit = false;
    const timers = [];
    const finish = (fn, value) => {
      if (done) return;
      done = true;
      timers.forEach(clearTimeout);
      fn(value);
    };
    const maybeEnd = () => {
      if (done || running > 0) return;
      if (quotaHit) finish(reject, new ServiceLimit("workers-ai quota"));
      else if (next >= models.length) finish(resolve, null);
    };
    const launch = () => {
      if (done || quotaHit || next >= models.length) return;
      const model = models[next++];
      running++;
      Promise.resolve()
        .then(() => env.AI.run(model, {
          messages,
          max_completion_tokens: maxTokens,
          max_tokens: maxTokens,
          temperature: 0.3,
          chat_template_kwargs: { enable_thinking: false },
        }))
        .then((result) => {
          const answer = extract(result);
          if (answer) finish(resolve, { answer, model });
          else launch();
        }, (e) => {
          if (isQuotaError(e)) quotaHit = true;
          else launch();
        })
        .finally(() => { running--; maybeEnd(); });
      timers.push(setTimeout(launch, hedgeMs));
    };
    timers.push(setTimeout(() => finish(resolve, null), deadlineMs));
    launch();
  });
}

async function askFallback(env, messages, maxTokens) {
  if (!env.FALLBACK_URL || !env.FALLBACK_KEY) return null;
  const url = env.FALLBACK_URL.replace(/\/+$/, "") + "/chat/completions";
  const r = await withTimeout(fetch(url, {
    method: "POST",
    headers: { "content-type": "application/json", authorization: `Bearer ${env.FALLBACK_KEY}` },
    body: JSON.stringify({ model: env.FALLBACK_MODEL, messages, max_tokens: maxTokens, temperature: 0.3 }),
  }), num(env.TIMEOUT_MS, 12000));
  if (!r.ok) return null;
  const answer = extract(await r.json());
  return answer ? { answer, model: env.FALLBACK_MODEL } : null;
}

// MARK: - API приложения

export async function handleAnswer(request, env, now = Date.now(), ctx) {
  const id = await identify(request, env, now);
  if (!id.key) return json(400, { error: "bad_device" });
  if (Number(request.headers.get("content-length") || 0) > 16384) return json(413, { error: "too_large" });

  let body;
  try { body = await request.json(); } catch { return json(400, { error: "bad_json" }); }
  const v = validate(body);
  if (!v.ok) return json(400, { error: v.error });
  if (v.value.task === "summary" && !canSummarize(id.plan)) return json(403, { error: "pro_required", plan: id.plan });

  const limit = limitsFor(id.plan).ai;
  const perMinute = num(env.PER_MINUTE, 15);
  const checks = [take(env, id.key, "ai", limit, perMinute, now)];
  // IP-предел — защита от сброса номера устройства; вошедших он не касается.
  if (!id.user) checks.push(take(env, "ip:" + (request.headers.get("cf-connecting-ip") || "unknown"), "ai", num(env.IP_DAILY, 400), perMinute * 3, now));
  const [d, i] = await Promise.all(checks);
  if (!d.ok) return json(429, { error: d.reason, limit, plan: id.plan });
  if (i && !i.ok) return json(429, { error: i.reason, limit, plan: id.plan });

  const messages = buildMessages(v.value);
  const maxTokens = v.value.task === "summary" ? 320 : 220;
  try {
    let res = null;
    let limited = false;
    try {
      res = await askWorkersAI(env, messages, maxTokens);
    } catch (e) {
      if (e instanceof ServiceLimit) limited = true; else throw e;
    }
    if (!res) res = await askFallback(env, messages, maxTokens);
    if (!res) return limited ? json(429, { error: "service_limit", limit, plan: id.plan }) : json(503, { error: "unavailable" });
    countGlobal(env, ctx, "ai", now);
    return json(200, { answer: res.answer, remaining: d.remaining, limit, plan: id.plan });
  } catch {
    return json(503, { error: "unavailable" });
  }
}

export async function handleUse(request, env, now = Date.now(), ctx) {
  const id = await identify(request, env, now);
  if (!id.key) return json(400, { error: "bad_device" });
  let body;
  try { body = await request.json(); } catch { return json(400, { error: "bad_json" }); }
  const feature = body && body.feature;
  if (feature !== "currency") return json(400, { error: "bad_feature" });
  const limit = limitsFor(id.plan).currency;
  const r = await take(env, id.key, feature, limit, 60, now);
  if (!r.ok) return json(429, { error: r.reason, limit, plan: id.plan });
  countGlobal(env, ctx, feature, now);
  return json(200, { ok: true, remaining: r.remaining, limit, plan: id.plan });
}

export async function handleMe(request, env, now = Date.now()) {
  const id = await identify(request, env, now);
  const used = id.key ? await peek(env, id.key, now) : {};
  const u = id.user;
  return json(200, {
    plan: id.plan,
    signedIn: Boolean(u),
    email: u ? u.email : null,
    name: u ? u.name : null,
    proUntil: u && Number(u.pro_until) > now ? new Date(Number(u.pro_until)).toISOString() : null,
    limits: limitsFor(id.plan),
    used: { ai: used.ai || 0, currency: used.currency || 0 },
    unlimited: UNLIMITED,
    prices: { ...PRICES, available: isBillingConfigured(env) },
    subscription: u ? await subscriptionInfo(env, u.id) : null,
    proPage: new URL(request.url).origin + "/pro",
    providers: { google: isConfigured(env, "google"), yandex: isConfigured(env, "yandex") },
    cabinet: new URL(request.url).origin + "/account",
  });
}

async function subscriptionInfo(env, userId) {
  try {
    const sub = await subscriptionOf(env.DB, userId);
    return sub ? { plan: sub.plan, nextChargeAt: new Date(Number(sub.next_charge_at)).toISOString() } : null;
  } catch { return null; }
}

/** Одноразовая ссылка: приложение открывает сайт уже вошедшим (страница Pro или кабинет). */
async function handleWebLink(request, env, now) {
  const user = await userForToken(env.DB, bearer(request), now).catch(() => null);
  if (!user) return json(401, { error: "not_signed_in" });
  let next = "/pro";
  try { const b = await request.json(); if (b && b.next === "account") next = "/account"; } catch { /* по умолчанию — Pro */ }
  const code = await createWebLink(env.DB, user.id, now);
  return json(200, { url: `${new URL(request.url).origin}/auth/link?code=${code}&next=${next.slice(1)}` });
}

async function handleToken(request, env, now) {
  if (!env.DB) return json(503, { error: "accounts_unavailable" });
  let body;
  try { body = await request.json(); } catch { return json(400, { error: "bad_json" }); }
  const userId = await consumeAuthCode(env.DB, String(body.code || ""), String(body.verifier || ""), now);
  if (!userId) return json(400, { error: "bad_code" });
  return json(200, { token: await createSession(env.DB, userId, "app", now) });
}

async function handleLogout(request, env) {
  await deleteSession(env.DB, bearer(request));
  return json(200, { ok: true });
}

// MARK: - Сохранённые слова (только вошедшие)

async function handleSaved(request, env, now, path, method) {
  if (!env.DB) return json(503, { error: "accounts_unavailable" });
  const user = await userForToken(env.DB, bearer(request), now).catch(() => null);
  if (!user) return json(401, { error: "not_signed_in" });
  if (Number(request.headers.get("content-length") || 0) > 32768) return json(413, { error: "too_large" });
  let body = {};
  if (method === "POST" || method === "PATCH") {
    try { body = (await request.json()) || {}; } catch { return json(400, { error: "bad_json" }); }
    if (typeof body !== "object" || Array.isArray(body)) return json(400, { error: "bad_json" });
  }
  const m = path.match(/^\/v1\/(saved|folders)(?:\/([A-Za-z0-9-]{1,64}))?$/);
  if (!m) return json(404, { error: "not_found" });
  const [, kind, id] = m;
  try {
    if (kind === "saved" && !id && method === "GET") return json(200, await listSaved(env.DB, user.id));
    if (kind === "saved" && !id && method === "POST") return json(200, { word: await saveWord(env.DB, user.id, body, now) });
    if (kind === "saved" && id && method === "PATCH") return json(200, { word: await updateWord(env.DB, user.id, id, body, now) });
    if (kind === "saved" && id && method === "DELETE") { await deleteWord(env.DB, user.id, id); return json(200, { ok: true }); }
    if (kind === "folders" && !id && method === "POST") return json(200, { folder: await createFolder(env.DB, user.id, body, now) });
    if (kind === "folders" && id && method === "PATCH") return json(200, { folder: await renameFolder(env.DB, user.id, id, body) });
    if (kind === "folders" && id && method === "DELETE") { await deleteFolder(env.DB, user.id, id, now); return json(200, { ok: true }); }
  } catch (e) {
    if (e instanceof SavedError) return json(e.status, { error: e.code });
    return json(500, { error: "failed" });
  }
  return json(405, { error: "method_not_allowed" });
}

// MARK: - Сайт

/** Защита от поддельных форм: форма должна прийти с нашего же сайта. */
function sameOrigin(request) {
  const origin = request.headers.get("origin");
  if (origin && origin !== "null") return origin === new URL(request.url).origin;
  const site = request.headers.get("sec-fetch-site");
  return !site || site === "same-origin" || site === "none";
}

function redirect(location, headers = {}) {
  return new Response(null, { status: 303, headers: { location, "cache-control": "no-store", ...headers } });
}

async function webUser(request, env, now) {
  try { return await userForToken(env.DB, cookieToken(request), now); } catch { return null; }
}

async function handleAccount(request, env, now, message) {
  const lang = langOf(request);
  const user = await webUser(request, env, now);
  const plan = planOf(user, env, now);
  const used = user ? await peek(env, "u:" + user.id, now) : {};
  return accountPage(lang, {
    user, plan, limits: limitsFor(plan), used: { ai: used.ai || 0, currency: used.currency || 0 }, prices: PRICES, billing: isBillingConfigured(env),
    configured: { google: isConfigured(env, "google"), yandex: isConfigured(env, "yandex") }, message,
  });
}

async function handlePro(request, env, now, message) {
  const lang = langOf(request);
  const user = await webUser(request, env, now);
  const q = new URL(request.url).searchParams;
  if (!message && user && q.get("paid")) {
    const st = await paymentStatus(env.DB, user.id, parseInt(q.get("paid"), 10) || 0);
    message = proMessage(lang, st === "paid" ? "paid" : "processing");
  }
  if (!message && q.get("failed")) message = proMessage(lang, "failed");
  return proPage(lang, {
    user, plan: planOf(user, env, now), billing: isBillingConfigured(env), testMode: billingMode(env) === "test", recurring: recurringEnabled(env),
    prices: { month: PRICES.monthly, year: PRICES.yearly },
    subscription: user ? await subscriptionOf(env.DB, user.id).catch(() => null) : null,
    configured: { google: isConfigured(env, "google"), yandex: isConfigured(env, "yandex") }, message,
  });
}

async function handleCheckout(request, env, now) {
  const lang = langOf(request);
  if (!sameOrigin(request)) return staleFormPage(lang);
  const user = await webUser(request, env, now);
  if (!user) return redirect("/pro");
  const form = await request.formData();
  const plan = String(form.get("plan") || "");
  if (plan !== "month" && plan !== "year") return handlePro(request, env, now, proMessage(lang, "badPlan"));
  const already = await subscriptionOf(env.DB, user.id).catch(() => null);
  const co = await createCheckout(env, user, plan, form.get("renew") === "1" && !already, lang, now);
  if (!co) return handlePro(request, env, now, proMessage(lang, "soon"));
  return redirect(co.url);
}

async function formParams(request) {
  const url = new URL(request.url);
  const out = Object.fromEntries(url.searchParams);
  if (request.method === "POST") {
    try { for (const [k, v] of (await request.formData()).entries()) out[k] = String(v); } catch { /* пустое тело */ }
  }
  return out;
}

async function handleAdmin(request, env, now) {
  const lang = langOf(request);
  const user = await webUser(request, env, now);
  if (planOf(user, env, now) !== "owner") return forbiddenPage(lang);
  let message = null;
  if (request.method === "POST") {
    if (!sameOrigin(request)) return staleFormPage(lang);
    const form = await request.formData();
    const email = String(form.get("email") || "").trim();
    const months = Math.max(0, Math.min(120, parseInt(form.get("months"), 10) || 0));
    const users = email ? await findUsersByEmail(env.DB, email) : [];
    for (const u of users) await grantPro(env.DB, u.id, months, now);
    message = users.length ? adminMessage(lang, "ok", `${email} — ${months > 0 ? "Pro +" + months : "Pro ✕"}`) : adminMessage(lang, "missing");
  }
  const s = await stats(env.DB, now);
  const g = await peek(env, "g:stats", now).catch(() => ({}));
  return adminPage(lang, { ...s, answersToday: g.ai || 0 }, message);
}

export default {
  async fetch(request, env, ctx) {
    const url = new URL(request.url);
    const path = url.pathname;
    const method = request.method;
    const now = Date.now();
    const lang = langOf(request);
    setContact(env.SELLER_EMAIL);

    if (method === "GET" && path === "/") {
      // Браузеру — домашняя страница (нужна Google для экрана входа), программам — статус.
      if ((request.headers.get("accept") || "").includes("text/html")) return homePage(lang);
      return json(200, { service: "Force Click Cloud", ok: true });
    }
    if (method === "POST" && path === "/v1/answer") return handleAnswer(request, env, now, ctx);
    if (method === "POST" && path === "/v1/use") return handleUse(request, env, now, ctx);
    if (method === "GET" && path === "/v1/me") return handleMe(request, env, now);
    if (method === "POST" && path === "/v1/auth/token") return handleToken(request, env, now);
    if (method === "POST" && path === "/v1/logout") return handleLogout(request, env);
    if (method === "POST" && path === "/v1/web-link") return handleWebLink(request, env, now);
    if (path.startsWith("/v1/saved") || path.startsWith("/v1/folders")) return handleSaved(request, env, now, path, method);

    if (method === "GET" && path === "/pro") return handlePro(request, env, now);
    if (method === "POST" && path === "/pro/checkout") return handleCheckout(request, env, now);
    if (method === "POST" && path === "/pro/cancel") {
      if (!sameOrigin(request)) return staleFormPage(lang);
      const user = await webUser(request, env, now);
      if (user) await cancelSubscription(env.DB, user.id, now);
      return handlePro(request, env, now, proMessage(lang, "renewOffDone"));
    }
    if (method === "GET" && path === "/offer") {
      return offerPage(lang, { name: env.SELLER_NAME, inn: env.SELLER_INN, email: env.SELLER_EMAIL, phone: env.SELLER_PHONE }, { month: PRICES.monthly, year: PRICES.yearly });
    }
    if (path === "/pay/result" && (method === "POST" || method === "GET")) {
      const params = await formParams(request);
      const answer = await handleResult(env, params, now).catch(() => null);
      // Диагностика уведомлений: номер платежа, принято ли, длина подписи (32 — MD5, 64 — SHA-256). Без сумм и данных карт.
      console.log(JSON.stringify({ ev: "pay_result", method: request.method, inv: params.InvId || null, ok: Boolean(answer), sigLen: String(params.SignatureValue || "").length }));
      return new Response(answer || "bad sign", { status: answer ? 200 : 400, headers: { "content-type": "text/plain; charset=utf-8" } });
    }
    if (path === "/pay/success" && (method === "GET" || method === "POST")) {
      const inv = parseInt((await formParams(request)).InvId, 10);
      return redirect(Number.isFinite(inv) ? `/pro?paid=${inv}` : "/pro");
    }
    if (path === "/pay/fail" && (method === "GET" || method === "POST")) return redirect("/pro?failed=1");
    if (method === "GET" && path === "/auth/link") {
      const q = url.searchParams;
      const userId = env.DB ? await consumeWebLink(env.DB, q.get("code"), now) : null;
      if (!userId) return redirect(q.get("next") === "account" ? "/account" : "/pro");
      const token = await createSession(env.DB, userId, "web", now);
      return redirect(q.get("next") === "account" ? "/account" : "/pro", { "set-cookie": sessionCookie(token) });
    }

    if (method === "GET" && path === "/privacy") return privacyPage(lang);
    if (method === "GET" && path === "/account") return handleAccount(request, env, now);
    if (method === "POST" && path === "/account/logout") {
      if (!sameOrigin(request)) return staleFormPage(lang);
      await deleteSession(env.DB, cookieToken(request));
      return redirect("/account", { "set-cookie": clearCookie() });
    }
    if (method === "POST" && path === "/account/delete") {
      if (!sameOrigin(request)) return staleFormPage(lang);
      const user = await webUser(request, env, now);
      if (user) await deleteUser(env.DB, user.id);
      return deletedPage(lang);
    }
    if (path === "/admin" && (method === "GET" || method === "POST")) return handleAdmin(request, env, now);
    if (path === "/admin/grant" && method === "POST") return handleAdmin(request, env, now);

    const auth = path.match(/^\/auth\/(callback\/)?(google|yandex)$/);
    if (auth && method === "GET") {
      const provider = auth[2];
      if (!auth[1]) {
        const r = await startAuth(request, env, provider, now);
        if (r instanceof Response) return r;
        return r.error === "not_configured" ? notConfiguredPage(lang, provider) : errorPage(lang, "failed");
      }
      const r = await finishAuth(request, env, provider, now);
      if (r.error === "not_configured") return notConfiguredPage(lang, provider);
      if (r.error) return errorPage(lang, r.error);
      if (r.kind === "app") return loginDonePage(lang, r.code);
      return redirect(r.next || "/account", { "set-cookie": sessionCookie(r.token) });
    }
    return json(404, { error: "not_found" });
  },

  // Автопродление Pro: раз в сутки (расписание — triggers.crons в wrangler.jsonc).
  async scheduled(event, env, ctx) {
    ctx.waitUntil(chargeDue(env, Date.now()));
  },
};
