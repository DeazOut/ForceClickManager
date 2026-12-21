// Аккаунты в Cloudflare D1: пользователи, сессии, одноразовые коды входа и состояния OAuth.
// Токены, коды и проверочные строки хранятся только в виде sha256.

const DAY = 24 * 3600 * 1000;
export const WEB_SESSION_DAYS = 30;
const CODE_TTL = 5 * 60 * 1000;
const STATE_TTL = 10 * 60 * 1000;

// MARK: - Криптография

export function base64url(bytes) {
  let s = "";
  for (const b of bytes) s += String.fromCharCode(b);
  return btoa(s).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

export function randomToken(bytes = 32) {
  return base64url(crypto.getRandomValues(new Uint8Array(bytes)));
}

export async function sha256(text) {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(text));
  return base64url(new Uint8Array(digest));
}

// MARK: - Тариф

export function ownerEmails(env) {
  return String((env && env.OWNER_EMAILS) || "")
    .split(/[,;\s]+/).map((s) => s.trim().toLowerCase()).filter(Boolean);
}

/** guest | free | pro | owner */
export function planOf(user, env, now = Date.now()) {
  if (!user) return "guest";
  if (user.email && ownerEmails(env).includes(String(user.email).toLowerCase())) return "owner";
  if (Number(user.pro_until) > now) return "pro";
  return "free";
}

// MARK: - Пользователи

export async function upsertUser(db, { provider, sub, email, name }, now = Date.now()) {
  const existing = await db.prepare("SELECT * FROM users WHERE provider = ? AND provider_sub = ?")
    .bind(provider, String(sub)).first();
  if (existing) {
    await db.prepare("UPDATE users SET email = ?, name = ?, last_seen = ? WHERE id = ?")
      .bind(email || existing.email, name || existing.name, now, existing.id).run();
    return { ...existing, email: email || existing.email, name: name || existing.name, last_seen: now };
  }
  const id = crypto.randomUUID();
  await db.prepare("INSERT INTO users (id, provider, provider_sub, email, name, pro_until, created_at, last_seen) VALUES (?, ?, ?, ?, ?, 0, ?, ?)")
    .bind(id, provider, String(sub), email || null, name || null, now, now).run();
  return { id, provider, provider_sub: String(sub), email: email || null, name: name || null, pro_until: 0, created_at: now, last_seen: now };
}

export async function getUser(db, id) {
  return db.prepare("SELECT * FROM users WHERE id = ?").bind(id).first();
}

export async function findUsersByEmail(db, email) {
  const r = await db.prepare("SELECT * FROM users WHERE lower(email) = lower(?)").bind(String(email).trim()).all();
  return r.results || [];
}

export async function deleteUser(db, userId) {
  // Платежи остаются (без личных данных) — это учёт доходов; автопродление отключается.
  await db.prepare("DELETE FROM subscriptions WHERE user_id = ?").bind(userId).run();
  await db.prepare("DELETE FROM saved_words WHERE user_id = ?").bind(userId).run();
  await db.prepare("DELETE FROM folders WHERE user_id = ?").bind(userId).run();
  await db.prepare("DELETE FROM sessions WHERE user_id = ?").bind(userId).run();
  await db.prepare("DELETE FROM auth_codes WHERE user_id = ?").bind(userId).run();
  await db.prepare("DELETE FROM users WHERE id = ?").bind(userId).run();
}

/** Продлевает Pro на months месяцев от текущего срока (или от now, если Pro уже кончился). months ≤ 0 — снять Pro. */
export async function grantPro(db, userId, months, now = Date.now()) {
  const user = await getUser(db, userId);
  if (!user) return null;
  let until = 0;
  if (months > 0) {
    const start = new Date(Math.max(Number(user.pro_until) || 0, now));
    start.setUTCMonth(start.getUTCMonth() + months);
    until = start.getTime();
  }
  await db.prepare("UPDATE users SET pro_until = ? WHERE id = ?").bind(until, userId).run();
  return { ...user, pro_until: until };
}

export async function stats(db, now = Date.now()) {
  const dayStart = Math.floor(now / DAY) * DAY;
  const row = await db.prepare(
    "SELECT COUNT(*) AS users, SUM(CASE WHEN pro_until > ? THEN 1 ELSE 0 END) AS pro, SUM(CASE WHEN created_at >= ? THEN 1 ELSE 0 END) AS new_today, SUM(CASE WHEN last_seen >= ? THEN 1 ELSE 0 END) AS active_today FROM users"
  ).bind(now, dayStart, dayStart).first();
  return { users: row.users || 0, pro: row.pro || 0, newToday: row.new_today || 0, activeToday: row.active_today || 0 };
}

// MARK: - Сессии

export async function createSession(db, userId, kind, now = Date.now()) {
  const token = randomToken();
  await db.prepare("INSERT INTO sessions (token_hash, user_id, kind, created_at, last_seen) VALUES (?, ?, ?, ?, ?)")
    .bind(await sha256(token), userId, kind, now, now).run();
  return token;
}

/** Пользователь по токену или null (неизвестный токен, просроченная веб-сессия, удалённый пользователь). */
export async function userForToken(db, token, now = Date.now()) {
  if (!db || !token || token.length > 200) return null;
  const hash = await sha256(token);
  const s = await db.prepare("SELECT * FROM sessions WHERE token_hash = ?").bind(hash).first();
  if (!s) return null;
  if (s.kind === "web" && now - Number(s.created_at) > WEB_SESSION_DAYS * DAY) {
    await db.prepare("DELETE FROM sessions WHERE token_hash = ?").bind(hash).run();
    return null;
  }
  const user = await getUser(db, s.user_id);
  if (!user) return null;
  if (now - Number(s.last_seen) > 3600 * 1000) {
    await db.prepare("UPDATE sessions SET last_seen = ? WHERE token_hash = ?").bind(now, hash).run();
    await db.prepare("UPDATE users SET last_seen = ? WHERE id = ?").bind(now, user.id).run();
  }
  return user;
}

export async function deleteSession(db, token) {
  if (!db || !token) return;
  await db.prepare("DELETE FROM sessions WHERE token_hash = ?").bind(await sha256(token)).run();
}

// MARK: - Вход из приложения: одноразовый код + проверочная строка (PKCE, S256)

export async function createAuthCode(db, userId, challenge, now = Date.now()) {
  const code = randomToken();
  await db.prepare("DELETE FROM auth_codes WHERE expires_at < ?").bind(now).run();
  await db.prepare("INSERT INTO auth_codes (code_hash, user_id, challenge, expires_at) VALUES (?, ?, ?, ?)")
    .bind(await sha256(code), userId, challenge, now + CODE_TTL).run();
  return code;
}

/** Код работает один раз и только с исходной проверочной строкой. Возвращает userId или null. */
export async function consumeAuthCode(db, code, verifier, now = Date.now()) {
  if (!code || !verifier || code.length > 200 || verifier.length > 200) return null;
  const hash = await sha256(code);
  const row = await db.prepare("SELECT * FROM auth_codes WHERE code_hash = ?").bind(hash).first();
  if (!row) return null;
  await db.prepare("DELETE FROM auth_codes WHERE code_hash = ?").bind(hash).run();
  if (Number(row.expires_at) < now) return null;
  if ((await sha256(verifier)) !== row.challenge) return null;
  return row.user_id;
}

/** Одноразовая ссылка входа на сайт из приложения (кнопка «Подробнее о Pro»): 2 минуты, без проверочной строки. */
export async function createWebLink(db, userId, now = Date.now()) {
  const code = randomToken();
  await db.prepare("INSERT INTO auth_codes (code_hash, user_id, challenge, expires_at) VALUES (?, ?, 'web-link', ?)")
    .bind(await sha256(code), userId, now + 2 * 60 * 1000).run();
  return code;
}

export async function consumeWebLink(db, code, now = Date.now()) {
  if (!code || code.length > 200) return null;
  const hash = await sha256(code);
  const row = await db.prepare("SELECT * FROM auth_codes WHERE code_hash = ?").bind(hash).first();
  if (!row) return null;
  await db.prepare("DELETE FROM auth_codes WHERE code_hash = ?").bind(hash).run();
  if (row.challenge !== "web-link" || Number(row.expires_at) < now) return null;
  return row.user_id;
}

// MARK: - Состояние OAuth

export async function saveState(db, { provider, origin, challenge }, now = Date.now()) {
  const state = randomToken(24);
  await db.prepare("DELETE FROM oauth_states WHERE expires_at < ?").bind(now).run();
  await db.prepare("INSERT INTO oauth_states (state, provider, origin, challenge, expires_at) VALUES (?, ?, ?, ?, ?)")
    .bind(state, provider, origin, challenge || null, now + STATE_TTL).run();
  return state;
}

export async function takeState(db, state, provider, now = Date.now()) {
  if (!state || state.length > 100) return null;
  const row = await db.prepare("SELECT * FROM oauth_states WHERE state = ?").bind(state).first();
  if (!row) return null;
  await db.prepare("DELETE FROM oauth_states WHERE state = ?").bind(state).run();
  if (row.provider !== provider || Number(row.expires_at) < now) return null;
  return row;
}
