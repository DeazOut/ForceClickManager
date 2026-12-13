// Вход через Google и Яндекс (OAuth 2.0, серверный обмен кода).
// Ключи — секреты Worker: GOOGLE_CLIENT_ID/SECRET, YANDEX_CLIENT_ID/SECRET.
// Из приложения: /auth/<provider>?app=1&challenge=<S256> → … → forceclickmanager://auth?code=<одноразовый код>.
// С сайта: /auth/<provider> → … → cookie сессии и /account.

import { createAuthCode, createSession, saveState, takeState, upsertUser } from "./db.js";

export const PROVIDERS = {
  google: {
    title: "Google",
    authorize: "https://accounts.google.com/o/oauth2/v2/auth",
    token: "https://oauth2.googleapis.com/token",
    params: { scope: "openid email profile", prompt: "select_account" },
    id: (env) => env.GOOGLE_CLIENT_ID,
    secret: (env) => env.GOOGLE_CLIENT_SECRET,
    async profile(accessToken) {
      const r = await fetch("https://openidconnect.googleapis.com/v1/userinfo", {
        headers: { authorization: `Bearer ${accessToken}` },
      });
      if (!r.ok) throw new Error("profile");
      const p = await r.json();
      if (!p.sub) throw new Error("profile");
      return { sub: p.sub, email: p.email_verified === false ? null : p.email || null, name: p.name || p.given_name || null };
    },
  },
  yandex: {
    title: "Яндекс",
    authorize: "https://oauth.yandex.ru/authorize",
    token: "https://oauth.yandex.ru/token",
    params: { scope: "login:email login:info" },
    id: (env) => env.YANDEX_CLIENT_ID,
    secret: (env) => env.YANDEX_CLIENT_SECRET,
    async profile(accessToken) {
      const r = await fetch("https://login.yandex.ru/info?format=json", {
        headers: { authorization: `OAuth ${accessToken}` },
      });
      if (!r.ok) throw new Error("profile");
      const p = await r.json();
      if (!p.id) throw new Error("profile");
      return { sub: p.id, email: p.default_email || null, name: p.real_name || p.display_name || p.login || null };
    },
  },
};

const CHALLENGE_RE = /^[A-Za-z0-9_-]{43}$/;

export function isConfigured(env, provider) {
  const p = PROVIDERS[provider];
  return Boolean(p && p.id(env) && p.secret(env) && env.DB);
}

export function callbackURL(request, provider) {
  return new URL(request.url).origin + "/auth/callback/" + provider;
}

/** Начало входа: сохраняет state и отправляет к провайдеру. Возвращает Response или { error }. */
export async function startAuth(request, env, provider, now = Date.now()) {
  if (!isConfigured(env, provider)) return { error: "not_configured" };
  const q = new URL(request.url).searchParams;
  const fromApp = q.get("app") === "1";
  const challenge = q.get("challenge") || "";
  if (fromApp && !CHALLENGE_RE.test(challenge)) return { error: "bad_request" };
  const p = PROVIDERS[provider];
  const origin = fromApp ? "app" : q.get("next") === "pro" ? "web-pro" : "web";
  const state = await saveState(env.DB, { provider, origin, challenge: fromApp ? challenge : null }, now);
  const url = new URL(p.authorize);
  url.searchParams.set("response_type", "code");
  url.searchParams.set("client_id", p.id(env));
  url.searchParams.set("redirect_uri", callbackURL(request, provider));
  url.searchParams.set("state", state);
  for (const [k, v] of Object.entries(p.params)) url.searchParams.set(k, v);
  return new Response(null, { status: 302, headers: { location: url.toString(), "cache-control": "no-store" } });
}

/**
 * Возврат от провайдера. Результат:
 *   { kind: "app", code }   — показать страницу «вернитесь в приложение» со ссылкой forceclickmanager://auth?code=…
 *   { kind: "web", token, next } — поставить cookie и открыть кабинет (/account) или страницу Pro (/pro)
 *   { error }               — denied | expired | failed | not_configured
 */
export async function finishAuth(request, env, provider, now = Date.now()) {
  if (!isConfigured(env, provider)) return { error: "not_configured" };
  const q = new URL(request.url).searchParams;
  const st = await takeState(env.DB, q.get("state"), provider, now);
  if (q.get("error")) return { error: "denied", origin: st ? st.origin : "web" };
  if (!st) return { error: "expired" };
  const code = q.get("code");
  if (!code || code.length > 2000) return { error: "failed", origin: st.origin };
  const p = PROVIDERS[provider];
  let profile;
  try {
    const r = await fetch(p.token, {
      method: "POST",
      headers: { "content-type": "application/x-www-form-urlencoded", accept: "application/json" },
      body: new URLSearchParams({
        grant_type: "authorization_code",
        code,
        client_id: p.id(env),
        client_secret: p.secret(env),
        redirect_uri: callbackURL(request, provider),
      }),
    });
    if (!r.ok) return { error: "failed", origin: st.origin };
    const t = await r.json();
    if (!t.access_token) return { error: "failed", origin: st.origin };
    profile = await p.profile(t.access_token);
  } catch {
    return { error: "failed", origin: st.origin };
  }
  const user = await upsertUser(env.DB, { provider, ...profile }, now);
  if (st.origin === "app") return { kind: "app", code: await createAuthCode(env.DB, user.id, st.challenge, now), user };
  return { kind: "web", token: await createSession(env.DB, user.id, "web", now), user, next: st.origin === "web-pro" ? "/pro" : "/account" };
}
