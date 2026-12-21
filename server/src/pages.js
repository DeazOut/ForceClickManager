// HTML-страницы: кабинет, админка, приватность, итог входа. Русский или английский — по языку браузера.

import { FAIR_USE } from "./plans.js";

const T = {
  ru: {
    account: "Аккаунт", signInTitle: "Войдите в Force Click Manager",
    signInText: "Без входа — 100 ответов нейросети в день, с аккаунтом — без лимита. Пересчёт валют всегда без лимита. Pro добавляет «Кратко» — пересказ страниц по ссылке.",
    google: "Войти через Google", yandex: "Войти через Яндекс", notConfigured: "Вход через %s пока не настроен.",
    plan: { guest: "Гость", free: "Бесплатный", pro: "Pro", owner: "Владелец" },
    today: "Сегодня", answers: "Ответы нейросети", currency: "Пересчёт валют", summary: "Пересказ страниц",
    unlimited: "без лимита", onlyPro: "только в Pro", included: "включено",
    proTitle: "Force Click Pro", proPerks: "Без лимита ответов и пересчётов, пересказ страниц по ссылке.",
    perMonth: "в месяц", perYear: "в год", soon: "Оплата скоро", proUntil: "Pro действует до %s",
    logout: "Выйти", del: "Удалить аккаунт", delConfirm: "Да, удалить аккаунт навсегда",
    delNote: "Удаляются имя, почта, тариф и все входы. Восстановить нельзя.",
    admin: "Администрирование", download: "Скачать приложение", privacy: "Приватность",
    tagline: "Сильно нажмите на слово в любой программе Mac — и сразу получите перевод, объяснение, пересчёт валют и единиц, карту по адресу.",
    homeText: "Force Click Manager — бесплатное приложение для macOS. Force Click Cloud — его сервер с нейросетью.",
    doneTitle: "Вход выполнен", doneText: "Вернитесь в Force Click Manager — он уже знает, что вы вошли.",
    openApp: "Открыть Force Click Manager", doneHint: "Если приложение не открылось само, нажмите кнопку.",
    errTitle: "Не удалось войти", errDenied: "Вход отменён.", errExpired: "Ссылка устарела. Начните вход заново.",
    errFailed: "Провайдер не подтвердил вход. Попробуйте ещё раз.", back: "Вернуться",
    users: "Пользователей", pros: "Pro сейчас", newToday: "Новых сегодня", activeToday: "Активных сегодня",
    grant: "Выдать Pro", revoke: "Снять Pro", email: "Почта", months: "Месяцев", grantOk: "Готово: %s",
    notFound: "Пользователь с такой почтой не найден.", forbidden: "Только для владельца.",
    deleted: "Аккаунт удалён.",
    privacyText: [
      "Force Click Cloud получает слово или фрагмент, предложение вокруг него, задачу и язык ответа. Эти тексты не сохраняются и не пишутся в журналы.",
      "Для дневных лимитов считается число запросов за текущие сутки по случайному номеру установки приложения, аккаунту и IP-адресу. Счётчики обнуляются каждые сутки.",
      "Если вы вошли, мы храним идентификатор от Google или Яндекса, почту, имя, тариф и даты входа. Токены входа хранятся только в виде хеша.",
      "Слова, которые вы сами сохраняете в закладки (слово, ответ, предложение, приложение, заметка, папки), хранятся в вашем аккаунте, пока вы их не удалите.",
      "Аккаунт можно удалить в кабинете в любой момент — данные удаляются сразу.",
      "Данные не продаются и не передаются третьим лицам. Сервер работает на Cloudflare.",
    ],
  },
  en: {
    account: "Account", signInTitle: "Sign in to Force Click Manager",
    signInText: "Without an account you get 100 AI answers a day, with an account — unlimited. Currency conversions are always unlimited. Pro adds Summary — summaries of linked pages.",
    google: "Sign in with Google", yandex: "Sign in with Yandex", notConfigured: "Sign-in with %s is not set up yet.",
    plan: { guest: "Guest", free: "Free", pro: "Pro", owner: "Owner" },
    today: "Today", answers: "AI answers", currency: "Currency conversions", summary: "Page summaries",
    unlimited: "unlimited", onlyPro: "Pro only", included: "included",
    proTitle: "Force Click Pro", proPerks: "Unlimited answers and conversions, page summaries from links.",
    perMonth: "per month", perYear: "per year", soon: "Payments coming soon", proUntil: "Pro is active until %s",
    logout: "Sign out", del: "Delete account", delConfirm: "Yes, delete my account forever",
    delNote: "Your name, email, plan and sign-ins are deleted. This cannot be undone.",
    admin: "Admin", download: "Download the app", privacy: "Privacy",
    tagline: "Force Click any word in any Mac app and instantly get a translation, an explanation, currency and unit conversions, a map for an address.",
    homeText: "Force Click Manager is a free macOS app. Force Click Cloud is its AI server.",
    doneTitle: "You're signed in", doneText: "Go back to Force Click Manager — it already knows you're signed in.",
    openApp: "Open Force Click Manager", doneHint: "If the app didn't open by itself, press the button.",
    errTitle: "Couldn't sign in", errDenied: "Sign-in was cancelled.", errExpired: "This link has expired. Start signing in again.",
    errFailed: "The provider didn't confirm the sign-in. Please try again.", back: "Back",
    users: "Users", pros: "Pro now", newToday: "New today", activeToday: "Active today",
    grant: "Grant Pro", revoke: "Remove Pro", email: "Email", months: "Months", grantOk: "Done: %s",
    notFound: "No user with this email.", forbidden: "Owner only.",
    deleted: "Your account was deleted.",
    privacyText: [
      "Force Click Cloud receives the word or fragment, the sentence around it, the task and the answer language. These texts are not stored or logged.",
      "To enforce daily limits we count today's requests per random app install ID, account and IP address. The counters reset every day.",
      "If you sign in, we keep the Google or Yandex account ID, email, name, plan and sign-in dates. Sign-in tokens are stored only as hashes.",
      "Words you save to bookmarks yourself (the word, the answer, the sentence, the app, your note, folders) are kept in your account until you delete them.",
      "You can delete your account in your account page at any time — the data is deleted immediately.",
      "Data is never sold or shared. The server runs on Cloudflare.",
    ],
  },
};

export function langOf(request) {
  const a = (request.headers.get("accept-language") || "").toLowerCase();
  return /^(ru|be|uk|kk)\b/.test(a.trim()) ? "ru" : "en";
}

export function esc(s) {
  return String(s ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
}

const fmt = (s, v) => s.replace("%s", v);

const CSS = `
:root{--bg:#f6f5f2;--card:#fff;--text:#1d1d1f;--muted:#6e6e73;--line:#e3e1dc;--accent:#e8a400;--accent-ink:#1d1d1f;--danger:#c0392b}
@media (prefers-color-scheme:dark){:root{--bg:#161616;--card:#222;--text:#f2f2f2;--muted:#a1a1a6;--line:#333;--accent:#ffc83d;--accent-ink:#161616;--danger:#ff6b5b}}
*{box-sizing:border-box}body{margin:0;background:var(--bg);color:var(--text);font:16px/1.5 -apple-system,BlinkMacSystemFont,"Segoe UI",Roboto,sans-serif}
main{max-width:560px;margin:0 auto;padding:28px 16px 48px}h1{font-size:26px;margin:0 0 6px}h2{font-size:18px;margin:0 0 10px}
p{margin:6px 0}.muted{color:var(--muted)}.card{background:var(--card);border:1px solid var(--line);border-radius:14px;padding:20px;margin:16px 0}
.btn{display:block;width:100%;text-align:center;padding:12px 16px;border-radius:10px;border:1px solid var(--line);background:var(--card);color:var(--text);font:inherit;font-weight:600;text-decoration:none;cursor:pointer;margin:8px 0}
.btn.primary{background:var(--accent);border-color:var(--accent);color:var(--accent-ink)}.btn[disabled]{opacity:.55;cursor:default}
.btn.danger{color:var(--danger)}.row{display:flex;justify-content:space-between;gap:12px;padding:8px 0;border-top:1px solid var(--line)}.row:first-of-type{border-top:0}
.badge{display:inline-block;padding:2px 10px;border-radius:99px;background:var(--accent);color:var(--accent-ink);font-size:13px;font-weight:700}
.prices{display:flex;gap:12px;margin:12px 0}.price{flex:1;border:1px solid var(--line);border-radius:10px;padding:12px;text-align:center}.price b{font-size:22px;display:block}
input{font:inherit;padding:10px;border-radius:8px;border:1px solid var(--line);background:var(--bg);color:var(--text);width:100%;margin:4px 0 8px}
details summary{cursor:pointer;color:var(--danger)}
footer{margin-top:40px;font-size:12px;display:flex;flex-wrap:wrap;gap:6px 14px}footer a{color:var(--muted);text-decoration:none}footer a:hover{text-decoration:underline}
.top{max-width:760px;margin:0 auto;padding:18px 16px 0;display:flex;align-items:center;justify-content:space-between;gap:12px;flex-wrap:wrap}
.brand{display:flex;align-items:center;gap:10px;font-weight:700;font-size:17px;color:var(--text);text-decoration:none}.brand img{border-radius:8px}
.top nav{display:flex;gap:8px;flex-wrap:wrap}
.nav{padding:9px 16px;border-radius:999px;border:1px solid var(--line);background:var(--card);color:var(--text);font-weight:600;font-size:15px;text-decoration:none;white-space:nowrap}
.nav:hover{border-color:var(--muted)}
.nav.pro{border:0;background:linear-gradient(135deg,#ffd54a,#ff9f0a);color:#1d1d1f;box-shadow:0 2px 10px rgba(255,159,10,.35)}
.nav.pro:hover{filter:brightness(1.05)}
.btn.primary{background:linear-gradient(135deg,#ffd54a,#ff9f0a);border:0;color:#1d1d1f}
.hero{text-align:center;padding:24px 0 8px}.hero h1{font-size:34px}.hero .actions{display:flex;gap:10px;justify-content:center;flex-wrap:wrap;margin-top:18px}
.hero .actions .btn{width:auto;display:inline-block;padding:13px 22px}
p a,label a{color:inherit;text-decoration:underline}.msg{padding:10px 14px;border-radius:10px;background:var(--card);border:1px solid var(--line);margin:12px 0}`;

export function html(lang, title, body, status = 200, extraHeaders = {}) {
  const doc = `<!doctype html><html lang="${lang}"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>${esc(title)}</title><style>${CSS}</style></head><body>${header(lang)}<main>${body}</main></body></html>`;
  return new Response(doc, {
    status,
    headers: {
      "content-type": "text/html; charset=utf-8",
      "cache-control": "no-store",
      "content-security-policy": "default-src 'none'; style-src 'unsafe-inline'; img-src https://raw.githubusercontent.com; form-action 'self' https://auth.robokassa.ru; frame-ancestors 'none'; base-uri 'none'",
      "x-content-type-options": "nosniff",
      // same-origin: браузер сообщает серверу источник формы (защита от поддельных форм), но не передаёт адрес чужим сайтам.
      "referrer-policy": "same-origin",
      ...extraHeaders,
    },
  });
}

let CONTACT = "";

/** Почта продавца для подвала и оферты (секрет SELLER_EMAIL). */
export function setContact(email) {
  CONTACT = email && /^[^\s@<>"]+@[^\s@<>"]+$/.test(email) ? email : "";
}

const NAV = {
  ru: { account: "Аккаунт", download: "Скачать", pro: "Купить Pro" },
  en: { account: "Account", download: "Download", pro: "Get Pro" },
};

const ICON = "https://raw.githubusercontent.com/DeazOut/ForceClickManager/main/docs/icon.png";

function header(lang) {
  const n = NAV[lang] || NAV.en;
  return `<header class="top"><a class="brand" href="/"><img src="${ICON}" alt="" width="32" height="32">Force Click Manager</a>
<nav><a class="nav" href="/account">${n.account}</a><a class="nav" href="https://github.com/DeazOut/ForceClickManager/releases/latest">${n.download}</a><a class="nav pro" href="/pro">★ ${n.pro}</a></nav></header>`;
}

/** Мелкий текст внизу: приватность, оферта и контакты обязательны для Google и Робокассы. */
function footer(t, owner) {
  const lang = t === T.ru ? "ru" : "en";
  return `<footer><a href="/privacy">${t.privacy}</a><a href="/offer">${P[lang].offer}</a>${CONTACT ? `<a href="mailto:${esc(CONTACT)}">${esc(CONTACT)}</a>` : ""}${owner ? `<a href="/admin">${t.admin}</a>` : ""}</footer>`;
}

const limitText = (t, n) => (n >= FAIR_USE ? t.unlimited : String(n));

/** Кабинет. info: { user, plan, limits, used, prices, configured: {google, yandex}, message } */
export function accountPage(lang, info) {
  const t = T[lang];
  const msg = info.message ? `<div class="msg">${esc(info.message)}</div>` : "";
  if (!info.user) {
    const btn = (p, title) => info.configured[p]
      ? `<a class="btn${p === "google" ? " primary" : ""}" href="/auth/${p}">${title}</a>`
      : `<button class="btn" disabled>${title}</button><p class="muted">${fmt(t.notConfigured, p === "google" ? "Google" : "Яндекс")}</p>`;
    return html(lang, t.account, `${msg}<h1>${t.signInTitle}</h1><p class="muted">${t.signInText}</p>
<div class="card">${btn("google", t.google)}${btn("yandex", t.yandex)}</div>${footer(t, false)}`);
  }
  const u = info.user;
  const plan = info.plan;
  const proActive = plan === "pro";
  const usage = `<div class="card"><h2>${t.today}</h2>
<div class="row"><span>${t.answers}</span><span>${info.used.ai} / ${limitText(t, info.limits.ai)}</span></div>
<div class="row"><span>${t.currency}</span><span>${info.used.currency} / ${limitText(t, info.limits.currency)}</span></div>
<div class="row"><span>${t.summary}</span><span>${plan === "pro" || plan === "owner" ? t.included : t.onlyPro}</span></div></div>`;
  const until = proActive ? `<p><b>${fmt(t.proUntil, new Date(Number(u.pro_until)).toLocaleDateString(lang === "ru" ? "ru-RU" : "en-US"))}</b></p>` : "";
  const pro = plan === "owner" ? "" : `<div class="card"><h2>${t.proTitle}</h2><p class="muted">${t.proPerks}</p>${until}
<div class="prices"><div class="price"><b>${esc(info.prices.monthly)}</b>${t.perMonth}</div><div class="price"><b>${esc(info.prices.yearly)}</b>${t.perYear}</div></div>
${info.billing ? `<a class="btn primary" href="/pro">${P[lang].buy}</a>` : `<button class="btn primary" disabled>${t.soon}</button>`}</div>`;
  return html(lang, t.account, `${msg}<h1>${esc(u.name || u.email || t.account)}</h1>
<p class="muted">${esc(u.email || "")} · <span class="badge">${t.plan[plan]}</span></p>${usage}${pro}
<form method="post" action="/account/logout"><button class="btn">${t.logout}</button></form>
<details><summary>${t.del}</summary><p class="muted">${t.delNote}</p><form method="post" action="/account/delete"><button class="btn danger">${t.delConfirm}</button></form></details>
${footer(t, plan === "owner")}`);
}

export function deletedPage(lang) {
  const t = T[lang];
  return html(lang, t.account, `<h1>${t.deleted}</h1>${footer(t, false)}`, 200, { "set-cookie": clearCookie() });
}

export function loginDonePage(lang, code) {
  const t = T[lang];
  const link = "forceclickmanager://auth?code=" + encodeURIComponent(code);
  return html(lang, t.doneTitle, `<h1>${t.doneTitle}</h1><p>${t.doneText}</p>
<div class="card"><a class="btn primary" href="${esc(link)}">${t.openApp}</a><p class="muted">${t.doneHint}</p></div>`, 200,
  { refresh: "0;url=" + link });
}

export function errorPage(lang, error, status = 400) {
  const t = T[lang];
  const text = { denied: t.errDenied, expired: t.errExpired, failed: t.errFailed }[error] || t.errFailed;
  return html(lang, t.errTitle, `<h1>${t.errTitle}</h1><p>${text}</p><a class="btn" href="/account">${t.back}</a>`, status);
}

export function notConfiguredPage(lang, provider) {
  const t = T[lang];
  return html(lang, t.errTitle, `<h1>${t.errTitle}</h1><p>${fmt(t.notConfigured, provider === "google" ? "Google" : "Яндекс")}</p><a class="btn" href="/account">${t.back}</a>`, 503);
}

/** Форма пришла не с нашего сайта или устарела. */
export function staleFormPage(lang) {
  const t = T[lang];
  const text = lang === "ru" ? "Форма устарела. Обновите страницу и попробуйте ещё раз." : "This form has expired. Refresh the page and try again.";
  return html(lang, t.errTitle, `<h1>${t.errTitle}</h1><p>${text}</p><a class="btn" href="/pro">${t.back}</a>`, 403);
}

export function forbiddenPage(lang) {
  const t = T[lang];
  return html(lang, t.admin, `<h1>${t.forbidden}</h1><a class="btn" href="/account">${t.back}</a>`, 403);
}

export function adminPage(lang, s, message) {
  const t = T[lang];
  const msg = message ? `<div class="msg">${esc(message)}</div>` : "";
  return html(lang, t.admin, `<h1>${t.admin}</h1>${msg}
<div class="card"><div class="row"><span>${t.users}</span><b>${s.users}</b></div><div class="row"><span>${t.pros}</span><b>${s.pro}</b></div>
<div class="row"><span>${t.newToday}</span><b>${s.newToday}</b></div><div class="row"><span>${t.activeToday}</span><b>${s.activeToday}</b></div>
<div class="row"><span>${t.answers} (${t.today.toLowerCase()})</span><b>${s.answersToday ?? "—"}</b></div></div>
<div class="card"><h2>${t.grant}</h2><form method="post" action="/admin/grant">
<label>${t.email}<input name="email" type="email" required autocomplete="off"></label>
<label>${t.months}<input name="months" type="number" min="0" max="120" value="1" required></label>
<button class="btn primary">${t.grant}</button></form>
<form method="post" action="/admin/grant"><input name="email" type="email" required placeholder="${t.email}" autocomplete="off"><input type="hidden" name="months" value="0"><button class="btn">${t.revoke}</button></form></div>
${footer(t, true)}`);
}

export function adminMessage(lang, key, value) {
  const t = T[lang];
  return key === "ok" ? fmt(t.grantOk, value) : t.notFound;
}

export function homePage(lang) {
  const t = T[lang];
  const n = NAV[lang] || NAV.en;
  return html(lang, "Force Click Manager", `<div class="hero"><h1>Force Click Manager</h1><p>${t.tagline}</p><p class="muted">${t.homeText}</p>
<div class="actions"><a class="btn primary" href="https://github.com/DeazOut/ForceClickManager/releases/latest">⬇ ${t.download}</a><a class="btn" href="/pro">★ ${n.pro}</a></div></div>
<div class="card"><a class="btn" href="https://github.com/DeazOut/ForceClickManager">GitHub</a><a class="btn" href="/account">${t.account}</a></div>${footer(t, false)}`);
}

export function privacyPage(lang) {
  const t = T[lang];
  return html(lang, t.privacy, `<h1>${t.privacy}</h1><div class="card">${t.privacyText.map((p) => `<p>${esc(p)}</p>`).join("")}</div>${footer(t, false)}`);
}

// MARK: - Cookie сессии сайта

export const COOKIE = "fcm_s";

export function sessionCookie(token, days = 30) {
  return `${COOKIE}=${token}; Path=/; Max-Age=${days * 86400}; HttpOnly; Secure; SameSite=Lax`;
}

export function clearCookie() {
  return `${COOKIE}=; Path=/; Max-Age=0; HttpOnly; Secure; SameSite=Lax`;
}

export function cookieToken(request) {
  const m = (request.headers.get("cookie") || "").match(/(?:^|;\s*)fcm_s=([A-Za-z0-9_-]{20,100})/);
  return m ? m[1] : null;
}

// MARK: - Pro и оплата

const P = {
  ru: {
    buy: "Оформить Pro", offer: "Оферта", title: "Force Click Pro",
    lead: "Force Click Manager бесплатен. Pro добавляет функции для тех, кто читает много, и помогает развитию приложения.",
    perks: ["«Кратко» — пересказ страницы по ссылке в 3–4 предложениях", "Всё из бесплатного аккаунта: ответы нейросети и пересчёт валют без лимита", "Новые функции Pro — по мере появления"],
    month: "1 месяц", year: "12 месяцев", perYearNote: "≈ 99 ₽ в месяц",
    renew: "Продлевать автоматически (только карты российских банков). Отключить можно в кабинете в любой момент.",
    agree: "Нажимая «Оплатить», вы принимаете условия <a href=\"/offer\">оферты</a>.",
    pay: "Оплатить", payNote: "Оплата в рублях через Robokassa: карты российских и зарубежных банков, СБП. Зарубежная карта спишет эквивалент в своей валюте.",
    signIn: "Чтобы оформить Pro, войдите — Pro привязывается к аккаунту.",
    soon: "Оплата скоро появится.", owner: "У владельца все возможности Pro уже включены.",
    active: "Pro действует до %s. Оплата продлит срок.", renewOn: "Автопродление включено, следующее списание — %s.",
    renewOff: "Отключить автопродление", renewOffDone: "Автопродление отключено. Pro действует до конца оплаченного срока.",
    paid: "Оплата прошла — Pro включён. Спасибо!", processing: "Оплата обрабатывается. Обновите страницу через минуту.",
    failed: "Оплата не прошла. Попробуйте ещё раз или другой картой.", badPlan: "Выберите тариф.",
    testMode: "Тестовый режим: платежи проходят без списания денег.",
  },
  en: {
    buy: "Get Pro", offer: "Terms", title: "Force Click Pro",
    lead: "Force Click Manager is free. Pro adds features for heavy readers and supports the app.",
    perks: ["Summary — a 3–4 sentence summary of a linked page", "Everything in the free account: unlimited AI answers and currency conversions", "New Pro features as they arrive"],
    month: "1 month", year: "12 months", perYearNote: "≈ 99 ₽ a month",
    renew: "Renew automatically (Russian bank cards only). You can turn it off on your account page at any time.",
    agree: "By pressing Pay you accept the <a href=\"/offer\">terms</a>.",
    pay: "Pay", payNote: "Paid in rubles via Robokassa: Russian and international cards, SBP. An international card is charged the equivalent in its currency.",
    signIn: "Sign in to get Pro — Pro is tied to your account.",
    soon: "Payments are coming soon.", owner: "The owner already has every Pro feature.",
    active: "Pro is active until %s. Paying again extends it.", renewOn: "Auto-renewal is on, next charge on %s.",
    renewOff: "Turn off auto-renewal", renewOffDone: "Auto-renewal is off. Pro stays active until the end of the paid period.",
    paid: "Payment received — Pro is on. Thank you!", processing: "The payment is being processed. Refresh in a minute.",
    failed: "The payment didn't go through. Try again or use another card.", badPlan: "Choose a plan.",
    testMode: "Test mode: payments go through without charging money.",
  },
};

export function proMessage(lang, key) {
  return P[lang][key] || "";
}

/** info: { user, plan, billing, prices: {month, year}, subscription, configured: {google, yandex}, message } */
export function proPage(lang, info) {
  const t = T[lang];
  const p = P[lang];
  const fmtDate = (ms) => new Date(Number(ms)).toLocaleDateString(lang === "ru" ? "ru-RU" : "en-US");
  const msg = info.message ? `<div class="msg">${esc(info.message)}</div>` : "";
  const perks = `<div class="card"><p>${p.lead}</p>${p.perks.map((x) => `<div class="row"><span>✓ ${esc(x)}</span></div>`).join("")}
<div class="prices"><div class="price"><b>${esc(info.prices.month)}</b>${p.month}</div><div class="price"><b>${esc(info.prices.year)}</b>${p.year}<br><span class="muted">${p.perYearNote}</span></div></div></div>`;
  let action;
  if (!info.billing) {
    action = `<div class="card"><button class="btn primary" disabled>${p.soon}</button></div>`;
  } else if (!info.user) {
    const btn = (prov, title) => info.configured[prov] ? `<a class="btn${prov === "google" ? " primary" : ""}" href="/auth/${prov}?next=pro">${title}</a>` : "";
    action = `<div class="card"><p>${p.signIn}</p>${btn("google", t.google)}${btn("yandex", t.yandex)}</div>`;
  } else if (info.plan === "owner" && !info.testMode) {
    action = `<div class="card"><p>${p.owner}</p></div>`;
  } else {
    const status = info.plan === "pro" ? `<p><b>${fmt(p.active, fmtDate(info.user.pro_until))}</b></p>` : "";
    const sub = info.subscription
      ? `<p class="muted">${fmt(p.renewOn, fmtDate(info.subscription.next_charge_at))}</p><form method="post" action="/pro/cancel"><button class="btn">${p.renewOff}</button></form>`
      : "";
    action = `<div class="card">${status}${sub}<form method="post" action="/pro/checkout">
<label class="row"><span><input type="radio" name="plan" value="month" checked style="width:auto;margin-right:8px">${p.month} — ${esc(info.prices.month)}</span></label>
<label class="row"><span><input type="radio" name="plan" value="year" style="width:auto;margin-right:8px">${p.year} — ${esc(info.prices.year)}</span></label>
${info.subscription || !info.recurring ? "" : `<label class="row"><span><input type="checkbox" name="renew" value="1" style="width:auto;margin-right:8px">${p.renew}</span></label>`}
<p class="muted">${p.agree}</p><button class="btn primary">${p.pay}</button><p class="muted">${p.payNote}</p></form></div>`;
  }
  const test = info.billing && info.testMode ? `<div class="msg">${p.testMode}</div>` : "";
  return html(lang, p.title, `${msg}${test}<h1>${p.title}</h1>${perks}${action}${footer(t, info.plan === "owner")}`);
}

/** Публичная оферта. seller: { name, inn, email, phone } — секреты SELLER_NAME, SELLER_INN, SELLER_EMAIL, SELLER_PHONE. */
export function offerPage(lang, seller, prices) {
  const t = T[lang];
  const name = esc(seller.name || "—");
  const inn = esc(seller.inn || "—");
  const email = esc(seller.email || "—");
  const phone = esc(seller.phone || "");
  const site = "https://force-click-cloud.deazout.workers.dev";
  const s = (n, title, items) => `<h2>${n}. ${title}</h2>${items.map((x, i) => `<p>${n}.${i + 1}. ${x}</p>`).join("")}`;
  const ru = `<h1>Публичная оферта</h1><p class="muted">о заключении договора об оказании услуг — доступ к Force Click Pro</p><div class="card">
${s(1, "Общие положения", [
  `Настоящая оферта — официальное предложение ${name}, плательщика налога на профессиональный доход (самозанятого), ИНН ${inn} (далее — Исполнитель), заключить договор об оказании услуг (далее — Договор) на изложенных ниже условиях в соответствии с пунктом 2 статьи 437 Гражданского кодекса РФ.`,
  "Договор считается заключённым с момента оплаты Услуги (акцепта оферты). Оплата означает полное и безоговорочное согласие Заказчика со всеми условиями оферты.",
  `Термины: Сайт — ${site}; Приложение — программа Force Click Manager для macOS; Аккаунт — учётная запись Заказчика на Сайте, созданная входом через Google или Яндекс; Заказчик — лицо, оплатившее Услугу; Услуга — описана в разделе 2.`,
])}
${s(2, "Предмет Договора", [
  "Исполнитель предоставляет Заказчику на оплаченный срок доступ к расширенным функциям сервиса Force Click Cloud для Приложения (Force Click Pro): пересказ страниц по ссылке («Кратко») и функции Pro, которые Исполнитель добавляет в дальнейшем; а также ответы нейросети и пересчёт валют без дневных лимитов (при разумном использовании — до 500 ответов в сутки). Доступ привязывается к Аккаунту Заказчика.",
  `Состав функций и цены публикуются на странице ${site}/pro. Услуга оказывается дистанционно через интернет.`,
  "Исполнитель вправе привлекать третьих лиц (хостинг, платёжный сервис, провайдеры входа) и отвечает за их действия перед Заказчиком как за свои.",
])}
${s(3, "Стоимость и порядок оплаты", [
  `Стоимость: ${esc(prices.month)} за 1 месяц или ${esc(prices.year)} за 12 месяцев. НДС не облагается (налог на профессиональный доход).`,
  "Оплата — в рублях, безналично, через платёжный сервис Robokassa (банковские карты, СБП и другие предложенные способы). Карта иностранного банка списывает эквивалент в своей валюте по курсу банка.",
  "Доступ включается сразу после подтверждения оплаты и действует оплаченный срок. Повторная оплата продлевает срок. Чек формируется автоматически и направляется Заказчику.",
])}
${s(4, "Автоматическое продление (рекуррентные платежи)", [
  "Если при оплате Заказчик отметил «Продлевать автоматически», он соглашается на ежемесячное (для тарифа на 1 месяц) или ежегодное (для тарифа на 12 месяцев) списание стоимости того же тарифа с той же карты в последний день оплаченного периода, без дополнительного подтверждения.",
  `Сумма списания равна действующей цене тарифа на дату оплаты (${esc(prices.month)} или ${esc(prices.year)}). Об изменении цены Исполнитель сообщает на Сайте не позднее чем за 10 дней до списания.`,
  `Заказчик может отключить автопродление в любой момент на странице ${site}/pro или написав на ${email}. Доступ сохраняется до конца оплаченного периода. Если списание не удалось, сервис повторяет попытку до трёх раз с интервалом в сутки, затем автопродление отключается.`,
  "Автопродление доступно для карт российских банков. Данные карты хранит и обрабатывает Robokassa, Исполнитель их не получает.",
])}
${s(5, "Права и обязанности Сторон", [
  "Исполнитель обязуется предоставить доступ к Услуге в оплаченном объёме, обеспечивать её работу и устранять сбои в разумный срок.",
  "Исполнитель вправе изменять оферту, публикуя новую редакцию на Сайте; изменения не затрагивают уже оплаченный период.",
  "Заказчик обязуется не передавать доступ к Аккаунту третьим лицам и не использовать Услугу для автоматизированных массовых запросов.",
  "Заказчик вправе отказаться от Услуги в любое время (статья 32 Закона «О защите прав потребителей»).",
])}
${s(6, "Возврат денежных средств", [
  `При отказе от Услуги Заказчик направляет запрос на ${email}. Исполнитель возвращает оплату за неиспользованные полные дни оплаченного периода в течение 10 дней на ту же карту через Robokassa.`,
  "Если Услуга не была оказана по вине Исполнителя (недоступна более суток), Исполнитель по выбору Заказчика продлевает доступ на время недоступности или возвращает оплату за этот период.",
])}
${s(7, "Персональные данные и конфиденциальность", [
  `Исполнитель обрабатывает персональные данные Заказчика (идентификатор аккаунта Google или Яндекс, адрес электронной почты, имя, сведения об оплатах) в соответствии с Федеральным законом от 27.07.2006 № 152-ФЗ «О персональных данных» и <a href="/privacy">политикой приватности</a> исключительно для оказания Услуги.`,
  "Тексты, которые Заказчик отправляет в сервис для ответа нейросети, не сохраняются.",
])}
${s(8, "Ответственность и форс-мажор", [
  "Услуга предоставляется «как есть». Ответы нейросети формируются автоматически и могут содержать неточности; Исполнитель не отвечает за решения, принятые Заказчиком на их основе.",
  "Ответственность Исполнителя ограничена суммой, уплаченной Заказчиком за текущий период.",
  "Стороны освобождаются от ответственности за неисполнение обязательств вследствие непреодолимой силы (действия властей, стихийные бедствия, масштабные сбои инфраструктуры интернета). Если такие обстоятельства длятся более 60 дней, каждая Сторона вправе отказаться от Договора.",
])}
${s(9, "Срок действия и разрешение споров", [
  "Оферта действует с момента публикации на Сайте до её отзыва. Договор действует до окончания оплаченного периода, а при включённом автопродлении — до его отключения.",
  `Споры решаются путём переговоров; претензии направляются на ${email}, срок ответа — 10 дней. Если спор не урегулирован, он рассматривается в суде по законодательству РФ. Язык Договора — русский.`,
])}
<h2>10. Реквизиты Исполнителя</h2><p>${name}<br>Плательщик налога на профессиональный доход (самозанятый)<br>ИНН: ${inn}<br>${phone ? `Телефон: ${phone}<br>` : ""}Эл. почта: ${email}<br>Сайт: ${site}</p>
</div>`;
  const en = `<h1>Terms of service</h1><p class="muted">for Force Click Pro. The legally binding version is the Russian offer (switch the browser to Russian).</p><div class="card">
<p><b>Seller:</b> ${name}, self-employed (professional income tax payer, Russia), INN ${inn}, ${email}.</p>
<p><b>What you get:</b> Force Click Pro for the Force Click Manager app: page summaries from links (Summary) and future Pro features, plus unlimited AI answers (fair use, up to 500 a day) and currency conversions, tied to your Google or Yandex account.</p>
<p><b>Price:</b> ${esc(prices.month)} for 1 month or ${esc(prices.year)} for 12 months, charged in rubles via Robokassa. Pro starts once the payment is confirmed; paying again extends it.</p>
<p><b>Auto-renewal</b> (Russian bank cards only) charges the same period at the end of each paid period if you opted in. Turn it off any time at ${site}/pro; Pro stays until the end of the paid period.</p>
<p><b>Refunds:</b> full refund within 14 days if you haven't used more than the free plan allows; otherwise for unused full months. Write to ${email}.</p>
<p><b>Liability:</b> the service is provided as is; AI answers may be inaccurate. Card data is processed by Robokassa only. Privacy: <a href="/privacy">privacy policy</a>.</p>
</div>`;
  return html(lang, lang === "ru" ? "Оферта" : "Terms", (lang === "ru" ? ru : en) + footer(t, false));
}
