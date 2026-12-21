# Ответ по выделенному тексту: план реализации

> Исполнение: Native (я сам, в этой сессии). Шаги в формате чекбоксов.

**Цель.** Пункт «Спросить Force Click Manager» в контекстном меню выделенного текста и ответ по выделению длиной до 3 500 символов.

**Архитектура.**
- Служба macOS (NSServices) передаёт выделенный текст через буфер обмена в `ServiceProvider`. Тот вызывает `InvocationCoordinator.invoke(selection:app:)`, и дальше работает обычный путь `proceed`.
- Сервер и приложение принимают текст до 3 500 символов.

**Стек.** Swift 5, AppKit; Cloudflare Worker (JS), `node --test`.

**Дизайн.** `docs/superpowers/specs/2026-12-21-selection-ask-design.md`.

## Общие ограничения

- Лимит текста: 3 500 символов для всех задач. Контекст — 800 символов.
- Название службы по умолчанию — «Спросить Force Click Manager» (`CFBundleDevelopmentRegion` = ru). Переводы на 10 языков лежат в `<lang>.lproj/ServicesMenu.strings`.
- Выделенный текст не журналируем.

## На что смотреть при проверке

1. Пустое выделение или одни пробелы: служба ничего не показывает, кроме короткой подсказки «Текст не найден».
2. Выделение длиннее 3 500 символов: текст обрезается, ошибки `text_too_long` нет.
3. Приложение на паузе: служба ничего не делает, как и Force Click.
4. Выделение — адрес, сумма или дата: показывается смарт-карточка, а не ответ нейросети.
5. Без входа запрос считается в дневной лимит, как обычный ответ.

---

### Задача 1. Сервер: длинный текст

**Файлы:** `server/src/prompt.js`, `server/src/index.js`, `server/test/worker.test.mjs`.

**Интерфейсы:**
- `LIMITS.text` = 3500;
- `LONG_TEXT` = 500;
- `maxTokensFor(task, text)`: 320 для summary; 700 для translate, если текст длиннее `LONG_TEXT`; 400 для остальных длинных; 220 иначе;
- `taskInstruction("translate", lang, long=true)` — полный перевод.

Шаги:
- [ ] Тест: `validate({text: "a".repeat(3000)})` проходит; на 3 600 символах ошибка `text_too_long`. `maxTokensFor("translate", "x".repeat(600)) === 700`. Для длинного перевода промпт содержит «whole fragment».
- [ ] Реализовать и прогнать `node --test test/*.test.mjs`: всё зелёное.

### Задача 2. Приложение: длина текста и вызов по выделению

**Файлы:**
- `Answer/AnswerClients.swift` (prefix 3500);
- `Core/PromptBuilder.swift` (`maxTextLength` 3500, полный перевод длинного текста);
- `Invocation/InvocationCoordinator.swift` (`invoke(selection: String, app: AppInfo?)`);
- новый `App/ServiceProvider.swift`;
- `App/AppDelegate.swift` (`NSApp.servicesProvider`, `NSUpdateDynamicServices()`);
- `Info.plist` (NSServices);
- `*.lproj/ServicesMenu.strings`; генератор проекта — папки lproj в ресурсах;
- тест `ForceClickManagerTests/ContentTests.swift`: `PromptBuilder.messages` для длинного перевода содержит «whole fragment», а цитата не обрезается до 3 500 символов.

Шаги:
- [ ] Тест PromptBuilder (падает).
- [ ] Реализация. Сборка и тесты на Mac через `run.sh`: все тесты зелёные.

### Задача 3. Выкладка и ручная проверка

- [ ] Деплой сервера; проверить, что запрос с текстом 3 000 символов возвращает не 400.
- [ ] Установить приложение, выполнить `/System/Library/CoreServices/pbs -update`.
- [ ] Пользователь проверяет правый клик → «Службы» → «Спросить Force Click Manager».
- [ ] Коммит и пуш.
