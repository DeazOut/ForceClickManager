// HTML-страницы: кабинет, админка, приватность, итог входа. Русский или английский — по языку браузера.

import { FAIR_USE } from "./plans.js";

const T = {
  ru: {
    account: "Аккаунт", signInTitle: "Войдите в Force Click Manager",
    signInText: "Все функции бесплатны. Без входа — 100 ответов нейросети в день, с аккаунтом — без лимита и закладки. Пересчёт валют всегда без лимита.",
    google: "Войти через Google", yandex: "Войти через Яндекс", notConfigured: "Вход через %s пока не настроен.",
    plan: { guest: "Гость", free: "Бесплатный", owner: "Владелец" },
    today: "Сегодня", answers: "Ответы нейросети", currency: "Пересчёт валют", summary: "Пересказ страниц",
    unlimited: "без лимита", included: "включено",
    logout: "Выйти", del: "Удалить аккаунт", delConfirm: "Да, удалить аккаунт навсегда",
    delNote: "Удаляются имя, почта, закладки и все входы. Восстановить нельзя.",
    admin: "Администрирование", download: "Скачать приложение", privacy: "Приватность",
    tagline: "Сильно нажмите на слово в любой программе Mac — и сразу получите перевод, объяснение, пересчёт валют и единиц, карту по адресу.",
    homeText: "Force Click Manager — бесплатное приложение для macOS. Force Click Cloud — его сервер с нейросетью.",
    doneTitle: "Вход выполнен", doneText: "Вернитесь в Force Click Manager — он уже знает, что вы вошли.",
    openApp: "Открыть Force Click Manager", doneHint: "Если приложение не открылось само, нажмите кнопку.",
    errTitle: "Не удалось войти", errDenied: "Вход отменён.", errExpired: "Ссылка устарела. Начните вход заново.",
    errFailed: "Провайдер не подтвердил вход. Попробуйте ещё раз.", back: "Вернуться",
    users: "Пользователей", newToday: "Новых сегодня", activeToday: "Активных сегодня",
    forbidden: "Только для владельца.",
    deleted: "Аккаунт удалён.",
    privacyText: [
      "Force Click Cloud получает слово или фрагмент, предложение вокруг него, задачу и язык ответа. Эти тексты не сохраняются и не пишутся в журналы.",
      "Для дневных лимитов считается число запросов за текущие сутки по случайному номеру установки приложения, аккаунту и IP-адресу. Счётчики обнуляются каждые сутки.",
      "Если вы вошли, мы храним идентификатор от Google или Яндекса, почту, имя и даты входа. Токены входа хранятся только в виде хеша.",
      "Слова, которые вы сами сохраняете в закладки (слово, ответ, предложение, приложение, заметка, папки), хранятся в вашем аккаунте, пока вы их не удалите.",
      "Аккаунт можно удалить в кабинете в любой момент — данные удаляются сразу.",
      "Данные не продаются и не передаются третьим лицам. Сервер работает на Cloudflare.",
    ],
  },
  en: {
    account: "Account", signInTitle: "Sign in to Force Click Manager",
    signInText: "Every feature is free. Without an account you get 100 AI answers a day; with an account — unlimited, plus bookmarks. Currency conversions are always unlimited.",
    google: "Sign in with Google", yandex: "Sign in with Yandex", notConfigured: "Sign-in with %s is not set up yet.",
    plan: { guest: "Guest", free: "Free", owner: "Owner" },
    today: "Today", answers: "AI answers", currency: "Currency conversions", summary: "Page summaries",
    unlimited: "unlimited", included: "included",
    logout: "Sign out", del: "Delete account", delConfirm: "Yes, delete my account forever",
    delNote: "Your name, email, bookmarks and sign-ins are deleted. This cannot be undone.",
    admin: "Admin", download: "Download the app", privacy: "Privacy",
    tagline: "Force Click any word in any Mac app and instantly get a translation, an explanation, currency and unit conversions, a map for an address.",
    homeText: "Force Click Manager is a free macOS app. Force Click Cloud is its AI server.",
    doneTitle: "You're signed in", doneText: "Go back to Force Click Manager — it already knows you're signed in.",
    openApp: "Open Force Click Manager", doneHint: "If the app didn't open by itself, press the button.",
    errTitle: "Couldn't sign in", errDenied: "Sign-in was cancelled.", errExpired: "This link has expired. Start signing in again.",
    errFailed: "The provider didn't confirm the sign-in. Please try again.", back: "Back",
    users: "Users", newToday: "New today", activeToday: "Active today",
    forbidden: "Owner only.",
    deleted: "Your account was deleted.",
    privacyText: [
      "Force Click Cloud receives the word or fragment, the sentence around it, the task and the answer language. These texts are not stored or logged.",
      "To enforce daily limits we count today's requests per random app install ID, account and IP address. The counters reset every day.",
      "If you sign in, we keep the Google or Yandex account ID, email, name and sign-in dates. Sign-in tokens are stored only as hashes.",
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
.nav.accent{border:0;background:linear-gradient(135deg,#ffd54a,#ff9f0a);color:#1d1d1f;box-shadow:0 2px 10px rgba(255,159,10,.35)}
.nav.accent:hover{filter:brightness(1.05)}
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
  ru: { account: "Аккаунт", download: "Скачать", support: "Поддержать" },
  en: { account: "Account", download: "Download", support: "Support" },
};

const ICON = "https://raw.githubusercontent.com/DeazOut/ForceClickManager/main/docs/icon.png";

function header(lang) {
  const n = NAV[lang] || NAV.en;
  return `<header class="top"><a class="brand" href="/"><img src="${ICON}" alt="" width="32" height="32">Force Click Manager</a>
<nav><a class="nav" href="/account">${n.account}</a><a class="nav" href="https://github.com/DeazOut/ForceClickManager/releases/latest">${n.download}</a><a class="nav accent" href="/support">☕ ${n.support}</a></nav></header>`;
}

/** Мелкий текст внизу: приватность и контакты (нужны Google для экрана входа). */
function footer(t, owner) {
  return `<footer><a href="/privacy">${t.privacy}</a>${CONTACT ? `<a href="mailto:${esc(CONTACT)}">${esc(CONTACT)}</a>` : ""}${owner ? `<a href="/admin">${t.admin}</a>` : ""}</footer>`;
}

const limitText = (t, n) => (n >= FAIR_USE ? t.unlimited : String(n));

/** Кабинет. info: { user, plan, limits, used, configured: {google, yandex}, message } */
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
  const usage = `<div class="card"><h2>${t.today}</h2>
<div class="row"><span>${t.answers}</span><span>${info.used.ai} / ${limitText(t, info.limits.ai)}</span></div>
<div class="row"><span>${t.currency}</span><span>${info.used.currency} / ${limitText(t, info.limits.currency)}</span></div>
<div class="row"><span>${t.summary}</span><span>${t.included}</span></div></div>`;
  const support = plan === "owner" ? "" : `<div class="card"><h2>${S[lang].title}</h2><p class="muted">${S[lang].lead}</p><a class="btn" href="/support">${S[lang].button}</a></div>`;
  return html(lang, t.account, `${msg}<h1>${esc(u.name || u.email || t.account)}</h1>
<p class="muted">${esc(u.email || "")} · <span class="badge">${t.plan[plan]}</span></p>${usage}${support}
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
  return html(lang, t.errTitle, `<h1>${t.errTitle}</h1><p>${text}</p><a class="btn" href="/account">${t.back}</a>`, 403);
}

export function forbiddenPage(lang) {
  const t = T[lang];
  return html(lang, t.admin, `<h1>${t.forbidden}</h1><a class="btn" href="/account">${t.back}</a>`, 403);
}

export function adminPage(lang, s) {
  const t = T[lang];
  return html(lang, t.admin, `<h1>${t.admin}</h1>
<div class="card"><div class="row"><span>${t.users}</span><b>${s.users}</b></div>
<div class="row"><span>${t.newToday}</span><b>${s.newToday}</b></div><div class="row"><span>${t.activeToday}</span><b>${s.activeToday}</b></div>
<div class="row"><span>${t.answers} (${t.today.toLowerCase()})</span><b>${s.answersToday ?? "—"}</b></div></div>
${footer(t, true)}`);
}

export function homePage(lang) {
  const t = T[lang];
  const n = NAV[lang] || NAV.en;
  return html(lang, "Force Click Manager", `<div class="hero"><h1>Force Click Manager</h1><p>${t.tagline}</p><p class="muted">${t.homeText}</p>
<div class="actions"><a class="btn primary" href="https://github.com/DeazOut/ForceClickManager/releases/latest">⬇ ${t.download}</a><a class="btn" href="/support">☕ ${n.support}</a></div></div>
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

// MARK: - Поддержать проект (донаты через CloudTips)

const S = {
  ru: {
    title: "Поддержать проект",
    lead: "Force Click Manager бесплатный, все функции доступны всем. Если приложение вам помогает, можно угостить автора чашкой кофе — это помогает оплачивать сервер и делать новые функции.",
    button: "☕ Поддержать",
    note: "Платёж добровольный, взамен ничего не начисляется. Оплата картой или через СБП на странице CloudTips (Т‑Банк).",
    soon: "Страница для поддержки скоро появится. Спасибо, что заглянули!",
  },
  en: {
    title: "Support the project",
    lead: "Force Click Manager is free, and every feature is available to everyone. If the app helps you, you can buy the author a coffee — it helps pay for the server and build new features.",
    button: "☕ Support",
    note: "The payment is voluntary and gives nothing in return. Pay by card or SBP on the CloudTips (T-Bank) page.",
    soon: "The support page is coming soon. Thanks for stopping by!",
  },
};

/** Адрес страницы донатов — только https. */
export function supportURL(env) {
  const raw = String((env && env.SUPPORT_URL) || "").trim();
  try { const u = new URL(raw); return u.protocol === "https:" ? u.href : null; } catch { return null; }
}

export function supportPage(lang, url) {
  const s = S[lang];
  const t = T[lang];
  const body = url
    ? `<div class="card"><p>${s.lead}</p><a class="btn primary" href="${esc(url)}" rel="noopener">${s.button}</a><p class="muted">${s.note}</p></div>`
    : `<div class="card"><p>${s.lead}</p><p class="muted">${s.soon}</p></div>`;
  return html(lang, s.title, `<h1>${s.title}</h1>${body}${footer(t, false)}`);
}
