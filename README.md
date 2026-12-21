<p align="center">
  <img src="docs/icon.png" width="128" height="128" alt="Force Click Manager icon">
</p>

<h1 align="center">Force Click Manager</h1>

<p align="center">
  <b>Force Click any word on your Mac — get a translation, an explanation, a map, a currency or unit conversion right next to it.</b><br>
  Free · works in any app · 11 interface languages · answers in any language
</p>

<p align="center">
  <a href="https://github.com/DeazOut/ForceClickManager/releases/latest/download/ForceClickManager.dmg"><img src="https://img.shields.io/badge/Download-.dmg-0A84FF?style=for-the-badge&logo=apple&logoColor=white" alt="Download"></a>
  <img src="https://img.shields.io/badge/macOS-13%2B-555?style=for-the-badge" alt="macOS 13+">
  <img src="https://img.shields.io/badge/Apple%20Silicon%20%2B%20Intel-universal-555?style=for-the-badge" alt="Universal">
</p>

<p align="center">
  <a href="README.ru.md">Читать на русском</a>
</p>

<p align="center">
  <img src="docs/screenshots/hero.png" width="860" alt="Address card with a map and a link preview">
</p>

## What it does

Point at a word in Safari, Chrome, TextEdit, Mail or almost any other app and press the trackpad firmly (Force Click) or hit **⌃⌥E**. A small card appears next to the word. The word is highlighted in yellow, just like in the macOS dictionary, and the card disappears as soon as you click elsewhere, switch apps or press Esc.

What the card shows depends on what is under your finger:

| Under your finger | You get |
|---|---|
| A word or phrase | A translation or a short explanation from the AI you choose. Buttons: Explain · Translate · Example · Copy · Open in Google |
| A link | A mini browser right in the card (like the link preview on iPhone), plus a one-tap AI **Summary** of the page. Your browser doesn’t follow the link |
| An address | A map with a pin and the places nearby. Open in Apple Maps, Google Maps or Yandex Maps |
| An amount — `$49`, `1 200 руб.`, `5k EUR`, `¥3000` | Instantly in your currency and the major ones (USD, EUR, GBP, CNY, JPY…) at today’s rate |
| Units — `72°F`, `5 miles`, `360 kPa`, `60 km/h`, `150 hp`, `6 acres` | A row of conversions within the same category; imperial first in the US, metric elsewhere |
| A date | The full date, “today / tomorrow / in 3 days”, the time in your time zone, and **Add to Calendar** |
| A phone number or email | Call · Message · Write · Copy |

Links, addresses, amounts, units and dates are recognized **on your Mac in milliseconds**, without any AI. The whole fragment is highlighted — even when it wraps onto the next line — and the card fades away as soon as you scroll, click elsewhere or switch apps.

<p align="center">
  <img src="docs/screenshots/answer.png" width="400" alt="AI explanation card">
  <img src="docs/screenshots/currency.png" width="400" alt="Currency card">
</p>
<p align="center">
  <img src="docs/screenshots/units.png" width="400" alt="Units card">
  <img src="docs/screenshots/date.png" width="400" alt="Date card">
</p>

## Download and install

1. **[Download ForceClickManager.dmg](https://github.com/DeazOut/ForceClickManager/releases/latest/download/ForceClickManager.dmg)** (universal: Apple Silicon and Intel, macOS 13 Ventura or newer).
2. Open the DMG and drag **Force Click Manager** onto **Applications**.
3. Open the app from Applications. Because it is free and not notarized by Apple, macOS will say it can’t verify the developer:
   - click **Done**, then open **System Settings → Privacy & Security**, scroll down and click **Open Anyway**;
   - or run once in Terminal: `xattr -dr com.apple.quarantine "/Applications/Force Click Manager.app"`.
4. The setup assistant opens. Pick your **interface language**, then allow **Accessibility** when macOS asks — it is needed to read the word under the pointer. (On macOS 27 this list is called *Device Control and Data Access*.)
5. Force Click any word. Done.

To start it automatically, turn on **Settings → General → Open at login**.

## Updates

Force Click Manager updates itself. Once a day it checks the latest release on GitHub; when a new version is out, it offers **Update and Relaunch** with a short “what’s new”. The update is downloaded from GitHub, its signature is checked against the installed app, and the app is replaced and relaunched — the Accessibility permission stays in place. You can also check manually from the menu bar icon → **Check for Updates…**, or turn automatic checks off in **Settings → General**.

## Languages

- **Interface:** English, Русский, Español, Deutsch, Français, 简体中文, 日本語, 한국어, Português, Italiano, Türkçe. By default it follows your macOS language; change it in **Settings → General → Interface language**. Menus and windows switch instantly.
- **Answers:** the AI can answer in 27 languages, independently of the interface language and of the language of the word — *Settings → Answer → Answer in*. “Same as interface” is the default.
- **Recognition:** numbers, dates and currencies are formatted for your language and region; your local currency always comes first.

## Choose where answers come from

| Source | Price | Where your text goes |
|---|---|---|
| **Force Click Cloud** (default) | free, no key: 100 answers a day, unlimited with a free account | our Cloudflare Worker, then Workers AI |
| macOS Dictionary | free, offline | nowhere |
| **GLM-4.7-Flash** by Z.ai | free, needs a free key from [z.ai](https://z.ai) | api.z.ai |
| OpenRouter free models | free, ~50 requests/day | OpenRouter and the model provider |
| **Ollama** | free, fully local | stays on your Mac (127.0.0.1 only) |
| OpenAI | paid | api.openai.com |
| Any OpenAI-compatible API (DeepSeek, Groq, LM Studio…) | depends | the URL you set |

Or skip AI entirely: the **Open Google** mode just opens a normal Google search for the word. Keys are stored in the macOS Keychain.

## Account and support

Force Click Manager is free, and every feature is available to everyone. Signing in with Google or Yandex (*Settings → Account*) removes the daily limit on AI answers and turns on bookmarks.

| | Without an account | With an account |
|---|---|---|
| AI answers (Force Click Cloud) | 100 a day | unlimited |
| Summary of selected text and linked pages | ✓ | ✓ |
| Currency conversions, units, dates, maps, link previews | ✓ | ✓ |
| Bookmarks with folders and notes | — | ✓ |

Your own answer source (Ollama or your own API key) is never limited. “Unlimited” means fair use: up to 500 answers a day. Account page: [force-click-cloud.deazout.workers.dev/account](https://force-click-cloud.deazout.workers.dev/account).

If the app helps you, you can [buy the author a coffee ☕](https://force-click-cloud.deazout.workers.dev/support). It's voluntary and gives nothing in return — everything stays free.

## How you trigger it

| Method | What you need |
|---|---|
| **Force Click** (default) | A Force Touch trackpad. The system dictionary pop-up is suppressed so the two don’t appear together |
| **Keyboard shortcut** ⌃⌥E (changeable) | Nothing — works on any Mac, with any mouse |
| Force Click via BetterTouchTool | BetterTouchTool, if the built-in detection doesn’t work on your Mac |

**Selection works too:** select text, release, then Force Click the selection.

## Privacy

- The default source, **Force Click Cloud**, sends only the word, the sentence around it, the task and the answer language, plus a random install ID used to count the daily limit. Text and answers are not stored or logged; only today's request counters are kept. If you sign in, the server stores your Google or Yandex account ID, email, name and plan — delete the account at any time on the account page. Full text: [privacy](https://force-click-cloud.deazout.workers.dev/privacy). Its code is in [`server/`](server).
- Prefer nothing to leave your Mac? Pick the macOS Dictionary or Ollama in *Settings → Answer*.
- Only a small fragment around the pointer is read — never the whole document. No screenshots. The clipboard changes only when you press Copy.
- Password fields and excluded apps (password managers by default) are skipped.
- No history is kept; source text, answers and keys are never logged.
- The word is passed to the AI as a quotation, so instructions hidden inside it are not executed.
- Link previews load without your cookies or accounts. Currency conversion downloads only the exchange rates.
- The update check asks api.github.com for the latest version number once a day and sends nothing about you; it can be turned off.

## FAQ

**Force Click Cloud doesn't answer in Russia.** The server runs on Cloudflare, which is often blocked in Russia. Turn on a VPN, or pick another answer source in *Settings → Answer* (the macOS Dictionary or Ollama work offline). The same applies to sign-in and the account page.

**Nothing happens when I Force Click.** Open *Settings → Trigger → Test the gesture*. If the pressure counter doesn’t grow, macOS doesn’t share the gesture on your Mac — use the keyboard shortcut or BetterTouchTool.

**“No text found”.** Some apps (games, images, some PDFs, terminals) don’t expose their text. Select the text first and Force Click the selection.

**The system dictionary still appears.** Make sure *Don’t open the system dictionary on Force Click* is on, or move Look Up to a three-finger tap in *System Settings → Trackpad*.

## Build from source

Requires macOS 13+ and Xcode 15+.

```bash
git clone https://github.com/DeazOut/ForceClickManager.git
cd ForceClickManager
xcodebuild -project ForceClickManager.xcodeproj -scheme ForceClickManager -configuration Release -derivedDataPath build build
# tests
xcodebuild -project ForceClickManager.xcodeproj -scheme ForceClickManager -derivedDataPath build test
# universal DMG for a release → dist/ForceClickManager.dmg
sh scripts/make_dmg.sh
```

README screenshots are taken by the app itself: `open -a "/Applications/Force Click Manager.app" --args --demo-screenshots ~/shots --demo-language en` opens sample text in TextEdit, triggers each card and captures it (needs Screen Recording permission; this mode runs only when launched with that flag).

`scripts/install.sh` builds, signs with a stable local certificate (so the Accessibility permission survives rebuilds) and installs to /Applications. Developer notes and the full test log (in Russian): [docs/DEVELOPMENT.ru.md](docs/DEVELOPMENT.ru.md).

```
ForceClickManager/
  App/           menu bar item, windows, main menu
  Invocation/    Force Click and hotkey triggers, Accessibility text extraction, the single invocation handler
  Card/          the floating card, smart cards (mini browser, map, conversions), highlight
  Core/          pure logic with tests: content detection, units, rates, search URLs, prompts, localization
  Answer/        Force Click Cloud, OpenAI-compatible clients, Ollama, macOS Dictionary
  Settings/      preferences (UserDefaults) and keys (Keychain)
  UI/            settings, setup assistant, gesture test
server/          Force Click Cloud: Cloudflare Worker + Workers AI (see server/README.md)
```
