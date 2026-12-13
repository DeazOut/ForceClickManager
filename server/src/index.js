// Force Click Cloud — бесплатный сервер ответов для Force Click Manager на Cloudflare Workers.
//
// POST /v1/answer  { task, text, context?, language }  + заголовок X-FCM-Device
//   → 200 { answer, remaining }
//   → 429 { error: "daily_limit" | "too_fast" | "service_limit" }
//
// Модель работает в Workers AI (без внешних ключей). Если бесплатные «нейроны» на сегодня закончились
// и задан запасной OpenAI-совместимый провайдер (FALLBACK_URL + секрет FALLBACK_KEY) — ответ даёт он.
// Тексты пользователей нигде не сохраняются и не пишутся в журналы.

import { buildMessages, cleanAnswer, validate } from "./prompt.js";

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

/** Счётчик запросов для одного ключа (устройство или IP): сутки (UTC) и текущая минута. */
export class Quota {
  constructor(state) {
    this.storage = state.storage;
  }

  async fetch(request) {
    const { daily, perMinute, now } = await request.json();
    const t = typeof now === "number" ? now : Date.now();
    const day = new Date(t).toISOString().slice(0, 10);
    const minute = Math.floor(t / 60000);
    const s = (await this.storage.get("s")) || { day, n: 0, minute, m: 0 };
    if (s.day !== day) { s.day = day; s.n = 0; }
    if (s.minute !== minute) { s.minute = minute; s.m = 0; }
    if (s.n >= daily) return Response.json({ ok: false, reason: "daily_limit", remaining: 0 });
    if (s.m >= perMinute) return Response.json({ ok: false, reason: "too_fast", remaining: daily - s.n });
    s.n += 1;
    s.m += 1;
    await this.storage.put("s", s);
    return Response.json({ ok: true, remaining: daily - s.n });
  }
}

async function take(env, key, daily, perMinute, now) {
  const stub = env.QUOTA.get(env.QUOTA.idFromName(key));
  const r = await stub.fetch("https://quota/take", {
    method: "POST",
    body: JSON.stringify({ daily, perMinute, now }),
  });
  return r.json();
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

// MARK: - Обработчик

export async function handleAnswer(request, env, now = Date.now()) {
  const device = request.headers.get("x-fcm-device") || "";
  if (!DEVICE_RE.test(device)) return json(400, { error: "bad_device" });
  if (Number(request.headers.get("content-length") || 0) > 16384) return json(413, { error: "too_large" });

  let body;
  try { body = await request.json(); } catch { return json(400, { error: "bad_json" }); }
  const v = validate(body);
  if (!v.ok) return json(400, { error: v.error });

  const daily = num(env.DEVICE_DAILY, 100);
  const perMinute = num(env.PER_MINUTE, 15);
  const ip = request.headers.get("cf-connecting-ip") || "unknown";
  const [d, i] = await Promise.all([
    take(env, "d:" + device, daily, perMinute, now),
    take(env, "ip:" + ip, num(env.IP_DAILY, 400), perMinute * 3, now),
  ]);
  if (!d.ok) return json(429, { error: d.reason, limit: daily });
  if (!i.ok) return json(429, { error: i.reason, limit: daily });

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
    if (!res) return limited ? json(429, { error: "service_limit" }) : json(503, { error: "unavailable" });
    return json(200, { answer: res.answer, remaining: d.remaining });
  } catch {
    return json(503, { error: "unavailable" });
  }
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    if (request.method === "GET" && url.pathname === "/") {
      return json(200, { service: "Force Click Cloud", ok: true });
    }
    if (request.method === "POST" && url.pathname === "/v1/answer") {
      return handleAnswer(request, env);
    }
    return json(404, { error: "not_found" });
  },
};
