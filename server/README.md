# Force Click Cloud

Free answer server for Force Click Manager on Cloudflare Workers. The app's default source **Force Click Cloud** calls it, so users get answers with no keys and nothing to install.

- **Model:** Workers AI (`@cf/google/gemma-4-26b-a4b-it`, with fallbacks `glm-4.7-flash` and `llama-3.2-3b`). No third-party keys. Free plan: 10,000 neurons/day ≈ 1,300–1,500 short answers/day.
- **Speed:** typically 1.3–2 s per answer. If a model is silent for `HEDGE_MS` (3.5 s), the next one starts in parallel and the first answer wins; `TIMEOUT_MS` (12 s) is the overall limit.
- **Limits:** 100 answers/day per device, 400/day per IP, 15/minute (Durable Objects on SQLite, free plan). Change them in `wrangler.jsonc`; keep `CloudConfig.dailyLimit` in the app in sync.
- **Abuse protection:** the server builds the prompt itself (the text is a quotation, max 500 characters; 3,500 for page summaries), so it can't be used as a general-purpose LLM proxy.
- **Privacy:** texts are not stored or logged. Only an anonymous random device ID is used for the daily counter.
- **When free neurons run out:** the server answers `429 service_limit`, and the app suggests another source. Optionally set a paid fallback (any OpenAI-compatible API): `FALLBACK_URL`, `FALLBACK_MODEL` in `vars` and `npx wrangler secret put FALLBACK_KEY`. With the Workers Paid plan ($5/month) Workers AI also continues past the free allocation at $0.011 per 1,000 neurons.

## Deploy

Requires Node.js 18+ and a free Cloudflare account.

```bash
cd server
npm test                 # local tests, no network
npx wrangler login       # opens the browser, click Allow
npx wrangler deploy      # prints https://force-click-cloud.<your-subdomain>.workers.dev
```

A new account first needs a workers.dev subdomain: *Compute → Workers & Pages → Subdomain*. Right after it is created, the address may resolve only over IPv6 for a few minutes, so the first checks can fail.

Production: https://force-click-cloud.deazout.workers.dev

Put the printed URL into `CloudConfig.endpoint` (ForceClickManager/Settings/Providers.swift) and release a new app version.

## API

`POST /v1/answer` with header `X-FCM-Device: <uuid>` and JSON body:

```json
{ "task": "auto | explain | translate | example | summary", "text": "serendipity", "context": "optional sentence", "language": "English" }
```

→ `200 {"answer": "...", "remaining": 99}` · `429 {"error": "daily_limit" | "too_fast" | "service_limit"}` · `400 {"error": "..."}`

---

# Force Click Cloud (по-русски)

Бесплатный сервер ответов на Cloudflare Workers. Источник «Force Click Cloud» в приложении ходит сюда — пользователям не нужны ключи и установка. Модель работает в Workers AI (бесплатно ~1 300–1 500 коротких ответов в сутки), лимиты — 100 ответов в день на устройство. Тексты не сохраняются.

Развернуть (нужны Node.js и бесплатный аккаунт Cloudflare): `npm test`, `npx wrangler login`, `npx wrangler deploy`. Полученный адрес вписать в `CloudConfig.endpoint` и выпустить новую версию приложения.
