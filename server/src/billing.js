// Оплата Force Click Pro через Робокассу.
//
// Секреты Worker: ROBOKASSA_LOGIN, ROBOKASSA_PASSWORD1, ROBOKASSA_PASSWORD2,
// ROBOKASSA_TEST_PASSWORD1, ROBOKASSA_TEST_PASSWORD2. Переменная ROBOKASSA_MODE: "test" (по умолчанию) или "live".
// Хеш подписи — как в технических настройках магазина: ROBOKASSA_HASH (по умолчанию SHA-256).
//
// Поток: /pro → POST /pro/checkout → Робокасса → ResultURL /pay/result (подпись Паролем #2) → Pro продлевается.
// Автопродление: первый платёж с Recurring=true, дальше раз в период cron вызывает chargeDue().

import { grantPro, getUser } from "./db.js";
import { OFFERS } from "./plans.js";

const PAY_URL = "https://auth.robokassa.ru/Merchant/Index.aspx";
const RECURRING_URL = "https://auth.robokassa.ru/Merchant/Recurring";
const DAY = 24 * 3600 * 1000;
export const MAX_FAILURES = 3;

export function billingMode(env) {
  return env.ROBOKASSA_MODE === "live" ? "live" : "test";
}

function passwords(env, test) {
  return test
    ? [env.ROBOKASSA_TEST_PASSWORD1, env.ROBOKASSA_TEST_PASSWORD2]
    : [env.ROBOKASSA_PASSWORD1, env.ROBOKASSA_PASSWORD2];
}

/** Автопродление включается после того, как Робокасса разрешит магазину рекуррентные платежи (ошибка 34 до этого). */
export function recurringEnabled(env) {
  return env.ROBOKASSA_RECURRING === "1";
}

export function isBillingConfigured(env) {
  const [p1, p2] = passwords(env, billingMode(env) === "test");
  return Boolean(env.DB && env.ROBOKASSA_LOGIN && p1 && p2);
}

export async function signature(env, text) {
  const algo = String(env.ROBOKASSA_HASH || "SHA-256").toUpperCase().replace(/^SHA(\d)/, "SHA-$1");
  const digest = await crypto.subtle.digest(algo, new TextEncoder().encode(text));
  return [...new Uint8Array(digest)].map((b) => b.toString(16).padStart(2, "0")).join("");
}

export function description(plan, lang = "ru") {
  if (lang === "en") return plan === "year" ? "Force Click Pro — 12 months" : "Force Click Pro — 1 month";
  return plan === "year" ? "Force Click Pro — 12 месяцев" : "Force Click Pro — 1 месяц";
}

/** Создаёт платёж и возвращает адрес страницы оплаты Робокассы. */
export async function createCheckout(env, user, plan, recurring, lang, now = Date.now()) {
  const offer = OFFERS[plan];
  if (!offer || !isBillingConfigured(env)) return null;
  const test = billingMode(env) === "test";
  const row = await env.DB.prepare(
    "INSERT INTO payments (user_id, plan, amount, recurring, status, test, created_at) VALUES (?, ?, ?, ?, 'pending', ?, ?) RETURNING inv_id"
  ).bind(user.id, plan, offer.amount, recurring && recurringEnabled(env) ? 1 : 0, test ? 1 : 0, now).first();
  const invId = row.inv_id;
  const [p1] = passwords(env, test);
  const url = new URL(PAY_URL);
  url.searchParams.set("MerchantLogin", env.ROBOKASSA_LOGIN);
  url.searchParams.set("OutSum", offer.amount);
  url.searchParams.set("InvId", String(invId));
  url.searchParams.set("Description", description(plan));
  url.searchParams.set("SignatureValue", await signature(env, `${env.ROBOKASSA_LOGIN}:${offer.amount}:${invId}:${p1}`));
  url.searchParams.set("Culture", lang === "en" ? "en" : "ru");
  if (user.email) url.searchParams.set("Email", user.email);
  if (recurring && recurringEnabled(env)) url.searchParams.set("Recurring", "true");
  if (test) url.searchParams.set("IsTest", "1");
  return { url: url.toString(), invId };
}

/**
 * Уведомление Робокассы об оплате (ResultURL). Проверяет подпись Паролем #2 и сумму,
 * продлевает Pro и включает/продолжает автопродление. Повторное уведомление ничего не меняет.
 * Возвращает текст ответа "OK<InvId>" или null, если уведомление поддельное.
 */
export async function handleResult(env, params, now = Date.now()) {
  const outSum = String(params.OutSum || "");
  const invId = parseInt(params.InvId, 10);
  const sig = String(params.SignatureValue || "").toLowerCase();
  if (!env.DB || !outSum || !Number.isFinite(invId) || !sig) return null;
  const pay = await env.DB.prepare("SELECT * FROM payments WHERE inv_id = ?").bind(invId).first();
  if (!pay) return null;
  const [, p2] = passwords(env, Boolean(pay.test));
  if (!p2) return null;
  const expected = await signature(env, `${outSum}:${invId}:${p2}`);
  if (expected !== sig) return null;
  if (Math.abs(parseFloat(outSum) - parseFloat(pay.amount)) > 0.009) return null;
  if (pay.status === "paid") return "OK" + invId;

  await env.DB.prepare("UPDATE payments SET status = 'paid', paid_at = ? WHERE inv_id = ?").bind(now, invId).run();
  const offer = OFFERS[pay.plan] || OFFERS.month;
  const user = await grantPro(env.DB, pay.user_id, offer.months, now);
  if (user && (pay.recurring || pay.parent_inv_id)) {
    const parent = pay.parent_inv_id || pay.inv_id;
    const next = Number(user.pro_until) - DAY / 2;
    if (pay.parent_inv_id) {
      await env.DB.prepare("UPDATE subscriptions SET next_charge_at = ?, failures = 0, updated_at = ? WHERE user_id = ? AND active = 1")
        .bind(next, now, pay.user_id).run();
    } else {
      await env.DB.prepare(
        "INSERT INTO subscriptions (user_id, plan, parent_inv_id, next_charge_at, failures, active, updated_at) VALUES (?, ?, ?, ?, 0, 1, ?) " +
        "ON CONFLICT(user_id) DO UPDATE SET plan = excluded.plan, parent_inv_id = excluded.parent_inv_id, next_charge_at = excluded.next_charge_at, failures = 0, active = 1, updated_at = excluded.updated_at"
      ).bind(pay.user_id, pay.plan, parent, next, now).run();
    }
  }
  return "OK" + invId;
}

export async function paymentStatus(db, userId, invId) {
  const row = await db.prepare("SELECT status FROM payments WHERE inv_id = ? AND user_id = ?").bind(invId, userId).first();
  return row ? row.status : null;
}

export async function subscriptionOf(db, userId) {
  if (!db) return null;
  return db.prepare("SELECT * FROM subscriptions WHERE user_id = ? AND active = 1").bind(userId).first();
}

export async function cancelSubscription(db, userId, now = Date.now()) {
  await db.prepare("UPDATE subscriptions SET active = 0, updated_at = ? WHERE user_id = ?").bind(now, userId).run();
}

/**
 * Автопродление: для подписок, у которых подошёл срок, создаёт дочерний платёж и просит Робокассу списать деньги.
 * Ответ "OK" значит только «операция создана» — Pro продлевается, когда придёт ResultURL.
 * Каждая попытка сдвигает следующую на сутки; после MAX_FAILURES неудач автопродление выключается.
 */
export async function chargeDue(env, now = Date.now(), fetchImpl = fetch) {
  if (!isBillingConfigured(env)) return { charged: 0 };
  const due = await env.DB.prepare("SELECT * FROM subscriptions WHERE active = 1 AND next_charge_at <= ? LIMIT 50").bind(now).all();
  let charged = 0;
  for (const sub of due.results || []) {
    if (sub.failures >= MAX_FAILURES) {
      await cancelSubscription(env.DB, sub.user_id, now);
      continue;
    }
    const user = await getUser(env.DB, sub.user_id);
    if (!user) { await cancelSubscription(env.DB, sub.user_id, now); continue; }
    await env.DB.prepare("UPDATE subscriptions SET next_charge_at = ?, failures = failures + 1, updated_at = ? WHERE user_id = ?")
      .bind(now + DAY, now, sub.user_id).run();
    const parent = await env.DB.prepare("SELECT test FROM payments WHERE inv_id = ?").bind(sub.parent_inv_id).first();
    const test = Boolean(parent && parent.test);
    const offer = OFFERS[sub.plan] || OFFERS.month;
    const row = await env.DB.prepare(
      "INSERT INTO payments (user_id, plan, amount, recurring, parent_inv_id, status, test, created_at) VALUES (?, ?, ?, 0, ?, 'pending', ?, ?) RETURNING inv_id"
    ).bind(sub.user_id, sub.plan, offer.amount, sub.parent_inv_id, test ? 1 : 0, now).first();
    const [p1] = passwords(env, test);
    const body = new URLSearchParams({
      MerchantLogin: env.ROBOKASSA_LOGIN,
      InvoiceID: String(row.inv_id),
      PreviousInvoiceID: String(sub.parent_inv_id),
      OutSum: offer.amount,
      Description: description(sub.plan),
      SignatureValue: await signature(env, `${env.ROBOKASSA_LOGIN}:${offer.amount}:${row.inv_id}:${p1}`),
    });
    try {
      const r = await fetchImpl(RECURRING_URL, { method: "POST", headers: { "content-type": "application/x-www-form-urlencoded" }, body });
      if (r.ok) charged++;
    } catch { /* следующая попытка — через сутки */ }
  }
  return { charged };
}
