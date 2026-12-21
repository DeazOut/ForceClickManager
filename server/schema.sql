-- База аккаунтов Force Click Cloud (Cloudflare D1).
-- Применить: npx wrangler d1 execute fcm --remote --file schema.sql
-- Тексты пользователей здесь не хранятся. Токены и коды — только sha256.

CREATE TABLE IF NOT EXISTS users (
  id TEXT PRIMARY KEY,
  provider TEXT NOT NULL,
  provider_sub TEXT NOT NULL,
  email TEXT,
  name TEXT,
  pro_until INTEGER NOT NULL DEFAULT 0,
  created_at INTEGER NOT NULL,
  last_seen INTEGER NOT NULL DEFAULT 0,
  UNIQUE (provider, provider_sub)
);
CREATE INDEX IF NOT EXISTS users_email ON users (email);

CREATE TABLE IF NOT EXISTS sessions (
  token_hash TEXT PRIMARY KEY,
  user_id TEXT NOT NULL,
  kind TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  last_seen INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS sessions_user ON sessions (user_id);

CREATE TABLE IF NOT EXISTS auth_codes (
  code_hash TEXT PRIMARY KEY,
  user_id TEXT NOT NULL,
  challenge TEXT NOT NULL,
  expires_at INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS oauth_states (
  state TEXT PRIMARY KEY,
  provider TEXT NOT NULL,
  origin TEXT NOT NULL,
  challenge TEXT,
  expires_at INTEGER NOT NULL
);

-- Оплата Pro через Робокассу. InvId — номер платежа в Робокассе.
CREATE TABLE IF NOT EXISTS payments (
  inv_id INTEGER PRIMARY KEY AUTOINCREMENT,
  user_id TEXT NOT NULL,
  plan TEXT NOT NULL,
  amount TEXT NOT NULL,
  recurring INTEGER NOT NULL DEFAULT 0,
  parent_inv_id INTEGER,
  status TEXT NOT NULL DEFAULT 'pending',
  test INTEGER NOT NULL DEFAULT 0,
  created_at INTEGER NOT NULL,
  paid_at INTEGER
);
CREATE INDEX IF NOT EXISTS payments_user ON payments (user_id);

-- Автопродление (только карты российских банков). Списание — по расписанию Worker.
CREATE TABLE IF NOT EXISTS subscriptions (
  user_id TEXT PRIMARY KEY,
  plan TEXT NOT NULL,
  parent_inv_id INTEGER NOT NULL,
  next_charge_at INTEGER NOT NULL,
  failures INTEGER NOT NULL DEFAULT 0,
  active INTEGER NOT NULL DEFAULT 1,
  updated_at INTEGER NOT NULL
);

-- Сохранённые слова (закладки) вошедших пользователей. folder_id NULL — папка «Сохранённое».
CREATE TABLE IF NOT EXISTS folders (
  id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL,
  name TEXT NOT NULL,
  created_at INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS folders_user ON folders (user_id);

CREATE TABLE IF NOT EXISTS saved_words (
  id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL,
  folder_id TEXT,
  text TEXT NOT NULL,
  answer TEXT,
  sentence TEXT,
  app TEXT,
  note TEXT,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS saved_user ON saved_words (user_id, created_at);
