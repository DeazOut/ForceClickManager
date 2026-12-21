import AppKit
import Combine

enum InvocationSource: String {
    case hotkey = "сочетание клавиш (или BetterTouchTool)"
    case forceClick = "сильное нажатие (встроенное)"
    case service = "пункт «Спросить Force Click Manager» в контекстном меню"

    var title: String { L(rawValue) }
}

/// Журнал экрана «Проверить жест». Хранится только в памяти, пока открыт экран проверки.
@MainActor
final class DiagnosticsLog: ObservableObject {
    static let shared = DiagnosticsLog()

    struct Entry: Identifiable {
        let id = UUID()
        let date: Date
        let source: InvocationSource
        let summary: String
        let success: Bool
    }

    /// Пока включено, вызовы только записываются сюда — ничего не отправляется и не открывается.
    @Published var isTesting = false
    @Published private(set) var entries: [Entry] = []
    @Published var accessibilityGranted = AXIsProcessTrusted()
    @Published var forceMonitorRunning = false
    @Published var pressureEvents = 0
    @Published var lastStage = 0

    func record(_ source: InvocationSource, _ outcome: ExtractionOutcome) {
        guard isTesting else { return }
        var ok = false
        if case .text = outcome { ok = true }
        entries.insert(Entry(date: Date(), source: source, summary: outcome.summary, success: ok), at: 0)
        if entries.count > 30 { entries.removeLast(entries.count - 30) }
    }

    func clear() {
        entries = []
        pressureEvents = 0
        lastStage = 0
    }
}

/// Единый обработчик вызова для всех способов запуска:
/// получить текст → применить приватность → открыть поиск или спросить модель → показать результат.
@MainActor
final class InvocationCoordinator {
    let settings = AppSettings.shared
    let diagnostics = DiagnosticsLog.shared
    let extractor = TextExtractor()
    let card = CardController()
    let highlighter = WordHighlighter()
    let toast = ToastController()
    private let sequencer = RequestSequencer()

    private var current: ExtractedText?
    private var pendingSelection: ExtractedText?
    private var currentAnchor: CGRect = .zero
    private var lastTask: AnswerTask = .auto

    var openSettings: (() -> Void)?
    /// Сильное нажатие пришлось на ссылку: отменить обычный щелчок по ней, чтобы браузер не перешёл по ссылке.
    var onLinkCard: (() -> Void)?
    private var lastSource: InvocationSource = .hotkey
    /// Последний запуск распознавания с экрана: новый вызов отменяет результат старого.
    private var ocrToken: UUID?

    init() {
        card.model.onAction = { [weak self] action in self?.handle(action) }
        card.onClose = { [weak self] in
            self?.sequencer.cancel()
            self?.highlighter.hide(animated: true)
        }
    }

    private var primaryHeight: CGFloat { NSScreen.screens.first?.frame.height ?? 0 }

    /// Для съёмки скриншотов (DemoShots): рамка карточки и подсветки, закрытие карточки.
    var cardFrame: CGRect? { card.frame }
    var highlightFrames: [CGRect] { highlighter.current }
    func dismissCard() { card.close() }

    /// Выделенный текст из контекстного меню («Службы»): карточка у указателя, дальше — как при сильном нажатии на выделение.
    func invoke(selection text: String, app: AppInfo?) {
        if settings.paused && !diagnostics.isTesting { return }
        let mouse = NSEvent.mouseLocation
        let pointerAnchor = CGRect(x: mouse.x - 2, y: mouse.y - 12, width: 4, height: 24)
        lastSource = .service
        sequencer.cancel()
        highlighter.hide()
        toast.hide()
        pendingSelection = nil
        ocrToken = nil
        Log.app.info("Вызов: \(InvocationSource.service.rawValue, privacy: .public)")
        QAReport.write("invoke source=\(InvocationSource.service.rawValue) length=\(text.count)")
        let info = app ?? AppInfo(pid: getpid())
        proceed(ExtractedText(text: text, kind: .selection, anchorAX: nil, sentence: nil,
                              app: info, method: "NSServices"), anchor: pointerAnchor)
    }

    /// point — точка вызова в координатах AppKit; по умолчанию — положение указателя.
    func invoke(source: InvocationSource, at point: CGPoint? = nil) {
        // Координаты и приложение фиксируем сразу, до появления своего окна.
        let mouse = point ?? NSEvent.mouseLocation
        let axPoint = CoordinateConverter.axPoint(fromCocoa: mouse, primaryScreenHeight: primaryHeight)
        let pointerAnchor = CGRect(x: mouse.x - 2, y: mouse.y - 12, width: 4, height: 24)

        if settings.paused && !diagnostics.isTesting { return }
        lastSource = source

        // Новый вызов отменяет предыдущую задачу.
        sequencer.cancel()
        highlighter.hide()
        toast.hide()
        pendingSelection = nil
        ocrToken = nil

        // Сочетание клавиш: сначала выделенный текст в активном приложении, где бы ни был указатель.
        if source == .hotkey, !diagnostics.isTesting,
           let sel = extractor.focusedSelection(excluded: Set(settings.excludedBundleIDs)) {
            Log.app.info("Вызов: \(source.rawValue, privacy: .public), выделение")
            QAReport.write("invoke source=\(source.rawValue) selection length=\(sel.text.count) app=\(sel.app.bundleID ?? "?")")
            proceed(sel, anchor: pointerAnchor)
            return
        }

        let outcome = extractor.extract(atAX: axPoint, excluded: Set(settings.excludedBundleIDs))
        Log.app.info("Вызов: \(source.rawValue, privacy: .public)")
        QAReport.write("invoke source=\(source.rawValue) mode=\(settings.resultMode.rawValue) provider=\(settings.provider.rawValue) testing=\(diagnostics.isTesting) outcome=\(outcome.summary)")
        if case .nothing = outcome { QAReport.write("ax-debug: \(extractor.lastDebug)") }

        if diagnostics.isTesting {
            diagnostics.record(source, outcome)
            showDiagnostic(outcome, source: source, anchor: pointerAnchor)
            return
        }

        switch outcome {
        case .noPermission:
            card.model.present(title: L("Нужен доступ «Универсальный доступ»"),
                               subtitle: "",
                               state: .permission)
            card.show(anchor: pointerAnchor)
        case .ownApp, .excluded:
            card.close()
        case .secureField:
            card.close()
            toast.show(L("Поле пароля — Force Click Manager его не читает"), near: mouse)
        case .nothing:
            card.close()
            // Приложение не отдало текст (например, «Книги»): пробуем распознать слово на экране.
            if #available(macOS 14.0, *), let pid = extractor.windowOwnerPid(at: axPoint), pid != getpid() {
                let app = AppInfo(pid: pid)
                if let b = app.bundleID, settings.excludedBundleIDs.contains(b) { return }
                guard ScreenOCR.hasPermission else {
                    ScreenOCR.requestPermissionOnce()
                    toast.show(L("Это приложение не отдаёт текст. Чтобы читать слова с экрана, разрешите Force Click Manager «Запись экрана» в Системных настройках."), near: mouse)
                    return
                }
                let token = UUID()
                ocrToken = token
                Task { @MainActor [weak self] in
                    let found = await ScreenOCR.extract(atAX: axPoint, pid: pid, app: app)
                    guard let self, self.ocrToken == token else { return }
                    if let t = found {
                        QAReport.write("ocr: «\(t.text)»")
                        self.proceed(t, anchor: self.anchor(for: t, fallback: pointerAnchor))
                    } else {
                        self.toast.show(L("Текст не найден — выделите его и нажмите ещё раз"), near: mouse)
                    }
                }
                return
            }
            // Нажатие мимо текста: без окна — короткая подсказка внизу экрана, исчезает сама.
            toast.show(L("Текст не найден — выделите его и нажмите ещё раз"), near: mouse)
        case .selectionUnverified(let t):
            pendingSelection = t
            current = nil
            currentAnchor = pointerAnchor
            card.model.present(title: shortTitle(t.text), subtitle: t.app.name, state: .confirmSelection)
            card.show(anchor: pointerAnchor)
        case .text(let t):
            proceed(t, anchor: anchor(for: t, fallback: pointerAnchor))
        }
    }

    private func anchor(for t: ExtractedText, fallback: CGRect) -> CGRect {
        guard let ax = t.anchorAX else { return fallback }
        let r = CoordinateConverter.cocoaRect(fromAX: ax, primaryScreenHeight: primaryHeight)
        // Большое выделение — привязываемся к указателю, а не к прямоугольнику на пол-экрана.
        return r.height > 80 ? fallback : r
    }

    private func proceed(_ t: ExtractedText, anchor: CGRect) {
        current = t
        currentAnchor = anchor
        let wordRect = highlightRect(for: t)

        // Тип текста определяется локально и мгновенно: ссылка, адрес, сумма, единицы, дата, телефон, почта.
        if settings.smartCards {
            let detection = ContentClassifier.detect(text: t.text, context: t.context, range: t.rangeInContext, linkURL: t.linkURL)
            QAReport.write("detected: \(detection.content) range=\(detection.range.map { NSStringFromRange($0) } ?? "-")")
            // Подсвечиваем и привязываем карточку ко всему найденному: «1 200 руб.», «12 декабря 2026 г.», адрес целиком.
            // Фрагмент может быть перенесён на следующую строку — тогда рамок несколько, по одной на строку.
            let entity = entityRects(detection.range, in: t, word: wordRect)
            if let entity { currentAnchor = entity.dropFirst().reduce(entity[0]) { $0.union($1) } }
            if presentSmart(detection.content, for: t) {
                let h: [CGRect] = t.linkURL == nil ? (entity ?? wordRect.map { [$0] } ?? []) : []
                if !h.isEmpty { highlighter.show(h) }
                return
            }
            currentAnchor = anchor
        }

        switch settings.resultMode {
        case .google:
            card.close()
            if let wordRect { highlighter.show(wordRect, autoHideAfter: 0.8) }
            openGoogle(t.text)
        case .card:
            request(.auto)
            if let wordRect { highlighter.show(wordRect) }
        }
    }

    // MARK: - Умные карточки

    private func presentSmart(_ detected: DetectedContent, for t: ExtractedText) -> Bool {
        switch detected {
        case .plain:
            return false

        case .link(let url):
            guard settings.linkPreview else { return false }
            if lastSource == .forceClick { onLinkCard?() }
            let model = LinkPreviewModel(url: url)
            model.buttons = [
                SmartButton(title: L("Открыть в браузере"), systemImage: "safari") { [weak self] in
                    NSWorkspace.shared.open(url); self?.card.close()
                },
                SmartButton(title: L("Кратко"), systemImage: "text.alignleft") { [weak self, weak model] in
                    if let model { self?.summarize(model) }
                },
                SmartButton(title: L("Копировать ссылку"), systemImage: "doc.on.doc") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(url.absoluteString, forType: .string)
                },
            ]
            showSmart(title: url.host ?? url.absoluteString, subtitle: L("Предпросмотр ссылки · без cookies и входа в аккаунты"), card: .link(model))
            return true

        case .address(let address):
            guard settings.mapPreview else { return false }
            let model = MapLookupModel(query: address)
            model.buttons = [
                SmartButton(title: L("Карты"), systemImage: "map") { [weak self] in self?.open(MapLinks.apple(address)) },
                SmartButton(title: L("Яндекс"), systemImage: "map.fill") { [weak self] in self?.open(MapLinks.yandex(address)) },
                SmartButton(title: "Google", systemImage: "globe") { [weak self] in self?.open(MapLinks.google(address)) },
                copyButton(address),
            ]
            showSmart(title: address, subtitle: L("Адрес"), card: .map(model))
            return true

        case .money(let amount, let currency, let text):
            let model = InfoCardModel(icon: "banknote", lines: ["\(text)"], note: settings.currencyOnline ? L("Загружаю курс…") : L("Пересчёт по курсу выключен в настройках."))
            model.buttons = [copyLines(model), explainButton()]
            showSmart(title: text, subtitle: L("Сумма"), card: .info(model))
            if settings.currencyOnline {
                Task { @MainActor [weak self, weak model] in
                    // Пересчёт валют считается на сервере по тарифу; без сети — пересчитываем.
                    if case .denied(let limit, let plan) = await CloudAPI.use("currency") {
                        guard let self, let model else { return }
                        model.note = CloudUpsell.currency(limit: limit, plan: plan)
                        model.buttons = self.upsellButtons(plan == .guest ? .signIn : .none) + [self.copyLines(model)]
                        model.objectWillChange.send()
                        return
                    }
                    do {
                        let r = try await CurrencyService.rates()
                        let lines = CurrencyRates.lines(amount: amount, currency: currency, rates: r.rates)
                        model?.lines = lines.isEmpty ? ["\(text)"] : lines
                        model?.note = lines.isEmpty ? LF("Нет курса для %@.", currency) : LF("Курс: %@, %@", r.source, r.date)
                    } catch {
                        model?.note = L("Не удалось загрузить курс.")
                    }
                }
            }
            return true

        case .measurement(let value, let unit, let text):
            let lines = UnitsConverter.convert(value: value, unit: unit)
            guard !lines.isEmpty else { return false }
            let model = InfoCardModel(icon: "ruler", lines: lines)
            model.buttons = [copyLines(model), explainButton()]
            showSmart(title: text, subtitle: L("Единицы измерения"), card: .info(model))
            return true

        case .date(let date, let tz, let hasTime, let text):
            let model = InfoCardModel(icon: "calendar", lines: Self.dateLines(date, sourceTZ: tz, hasTime: hasTime),
                                      note: DateText.relative(date, hasTime: hasTime))
            let title = t.sentence ?? text
            model.buttons = [
                SmartButton(title: L("В Календарь"), systemImage: "calendar.badge.plus") { [weak self] in
                    self?.addToCalendar(date: date, allDay: !hasTime, title: title)
                },
                copyLines(model),
            ]
            showSmart(title: text, subtitle: L("Дата и время"), card: .info(model))
            return true

        case .phone(let phone):
            let model = InfoCardModel(icon: "phone", lines: [phone])
            let digits = phone.filter { $0.isNumber || $0 == "+" }
            model.buttons = [
                SmartButton(title: L("Позвонить"), systemImage: "phone.arrow.up.right") { [weak self] in self?.open(URL(string: "tel:\(digits)")) },
                SmartButton(title: L("Сообщение"), systemImage: "message") { [weak self] in self?.open(URL(string: "sms:\(digits)")) },
                copyButton(phone),
            ]
            showSmart(title: phone, subtitle: L("Телефон"), card: .info(model))
            return true

        case .email(let email):
            let model = InfoCardModel(icon: "envelope", lines: [email])
            model.buttons = [
                SmartButton(title: L("Написать"), systemImage: "square.and.pencil") { [weak self] in self?.open(URL(string: "mailto:\(email)")) },
                copyButton(email),
            ]
            showSmart(title: email, subtitle: L("Почта"), card: .info(model))
            return true
        }
    }

    private func showSmart(title: String, subtitle: String, card smart: SmartCard) {
        card.model.present(title: shortTitle(title), subtitle: subtitle, state: .special, special: smart)
        card.show(anchor: currentAnchor)
    }

    private func open(_ url: URL?) {
        guard let url else { return }
        NSWorkspace.shared.open(url)
        card.close()
    }

    private func copyButton(_ text: String) -> SmartButton {
        SmartButton(title: L("Копировать"), systemImage: "doc.on.doc") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        }
    }

    private func copyLines(_ model: InfoCardModel) -> SmartButton {
        SmartButton(title: L("Копировать"), systemImage: "doc.on.doc") { [weak model] in
            guard let model else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(model.lines.joined(separator: "\n"), forType: .string)
        }
    }

    private func explainButton() -> SmartButton {
        SmartButton(title: L("Объяснить"), systemImage: "sparkles") { [weak self] in self?.request(.explain) }
    }

    /// Краткий пересказ страницы из мини-браузера выбранной моделью.
    private func summarize(_ model: LinkPreviewModel) {
        let client: AnswerProvider
        do { client = try AnswerProviderFactory.make(settings: settings) } catch {
            model.summary = message(for: error)
            return
        }
        model.summarizing = true
        model.summary = nil
        let language = settings.effectiveAnswerLanguage
        model.pageText { [weak self, weak model] text in
            guard let self, let model else { return }
            let page = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !page.isEmpty else {
                model.summarizing = false
                model.summary = model.loading ? L("Страница ещё загружается — попробуйте через секунду.") : L("На странице нет текста для пересказа.")
                return
            }
            self.sequencer.run({
                try await client.answer(task: .summary, text: page, context: nil, language: language)
            }, apply: { [weak model] result in
                model?.summarizing = false
                switch result {
                case .success(let a): model?.summary = a
                case .failure(let e): model?.summary = self.message(for: e)
                }
            })
        }
    }

    /// Закладка: слово, ответ из карточки, предложение и приложение — в выбранную папку.
    private func saveCurrent(folderId: String?) {
        guard let t = current else { return }
        guard CloudAccount.shared.signedIn else {
            card.model.saveHint = L("Войдите, чтобы сохранять слова в закладки.")
            return
        }
        var answer: String?
        if case .answer(let a) = card.model.state { answer = a }
        let model = card.model
        model.saveState = .saving
        Task { @MainActor in
            let store = SavedStore.shared
            if !store.loaded { await store.load() }
            if let w = await store.save(text: t.text, answer: answer, sentence: t.sentence, app: t.app.name, folderId: folderId) {
                model.saveState = .saved(store.folderName(w.folderId))
            } else {
                model.saveState = .failed(store.errorText ?? L("Не удалось сохранить."))
            }
        }
    }

    private func addToCalendar(date: Date, allDay: Bool, title: String) {
        let ics = ICSBuilder.event(start: date, allDay: allDay, title: String(title.prefix(120)))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ForceClickManager-event.ics")
        do {
            try ics.write(to: url, atomically: true, encoding: .utf8)
            NSWorkspace.shared.open(url)
            card.close()
        } catch {
            Log.app.error("Не удалось создать событие")
        }
    }

    static func dateLines(_ date: Date, sourceTZ: TimeZone?, hasTime: Bool) -> [String] {
        let f = DateFormatter()
        f.locale = Loc.locale
        f.dateStyle = .full
        f.timeStyle = hasTime ? .short : .none
        f.timeZone = .current
        var lines = [f.string(from: date) + (hasTime ? L(" (ваше время)") : "")]
        if hasTime, let tz = sourceTZ, tz.secondsFromGMT(for: date) != TimeZone.current.secondsFromGMT(for: date) {
            f.timeZone = tz
            lines.append(f.string(from: date) + " (\(tz.abbreviation(for: date) ?? tz.identifier))")
        }
        return lines
    }

    /// Рамки распознанного фрагмента в координатах AppKit, по одной на строку.
    /// nil — подсвечиваем только слово (фрагмент совпадает со словом или границы недоступны).
    private func entityRects(_ range: NSRange?, in t: ExtractedText, word: CGRect?) -> [CGRect]? {
        guard t.kind == .word, let range, let own = t.rangeInContext, range != own else { return nil }
        var ax = t.contextLineRects?(range) ?? []
        if ax.isEmpty, let one = t.contextBounds?(range) { ax = [one] }
        let rects = ax.map { CoordinateConverter.cocoaRect(fromAX: $0, primaryScreenHeight: primaryHeight) }
        guard let first = rects.first else { return nil }
        let union = rects.dropFirst().reduce(first) { $0.union($1) }
        if let word {
            let lineHeight = max(word.height, 8)
            guard union.insetBy(dx: -2, dy: -2).intersects(word),
                  rects.allSatisfy({ $0.height <= lineHeight * 1.8 }), rects.count <= 6 else {
                QAReport.write("entity rects отброшены: \(rects) слово: \(word)")
                return nil
            }
        }
        return rects
    }

    /// Подсвечиваем только слово (выделение и так видно), и только если известны его границы.
    private func highlightRect(for t: ExtractedText) -> CGRect? {
        guard t.kind == .word, let ax = t.anchorAX else { return nil }
        return CoordinateConverter.cocoaRect(fromAX: ax, primaryScreenHeight: primaryHeight)
    }

    private func request(_ task: AnswerTask) {
        guard let t = current else { return }
        lastTask = task
        let provider = settings.provider
        let subtitle = (task == .auto ? "" : task.title + " · ") + provider.shortTitle
        card.model.present(title: shortTitle(t.text), subtitle: subtitle, state: .loading)
        card.model.canAct = true
        card.show(anchor: currentAnchor)

        let client: AnswerProvider
        do {
            client = try AnswerProviderFactory.make(settings: settings)
        } catch {
            card.model.state = .error(message(for: error), retry: false)
            return
        }
        // Предложение вокруг слова — только если включено, и только в режиме ответа в карточке.
        let context = settings.includeContext ? t.sentence : nil
        let language = settings.effectiveAnswerLanguage
        let text = t.text
        sequencer.run({
            try await client.answer(task: task, text: text, context: context, language: language)
        }, apply: { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let answer):
                self.card.model.state = .answer(answer)
            case .failure(let error):
                if let upsell = Self.upsell(for: error) {
                    self.card.model.state = .upsell(self.message(for: error), upsell)
                    return
                }
                let retry = (error as? AnswerError)?.canRetry ?? true
                self.card.model.state = .error(self.message(for: error), retry: retry)
            }
        })
    }

    /// Лимит Force Click Cloud: гостю — войти, вошедшему — просто сообщение.
    static func upsell(for error: Error) -> Upsell? {
        switch error as? AnswerError {
        case .cloudDailyLimit(_, let plan)?: return plan == .guest ? .signIn : Upsell.none
        default: return nil
        }
    }

    private func upsellButtons(_ kind: Upsell) -> [SmartButton] {
        switch kind {
        case .signIn:
            return CloudLoginProvider.allCases.map { p in
                SmartButton(title: p.name, systemImage: "person.crop.circle") { [weak self] in self?.handle(.signIn(p)) }
            }
        case .none:
            return []
        }
    }

    private func handle(_ action: CardAction) {
        switch action {
        case .task(let t):
            request(t)
        case .retry:
            request(lastTask)
        case .copy:
            if case .answer(let a) = card.model.state {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(a, forType: .string)
                card.model.copied = true
            }
        case .google:
            if let t = current ?? pendingSelection { openGoogle(t.text) }
            card.close()
        case .useSelection:
            guard let t = pendingSelection else { return }
            pendingSelection = nil
            proceed(ExtractedText(text: t.text, kind: .selection, anchorAX: nil, sentence: nil,
                                  app: t.app, method: t.method), anchor: currentAnchor)
        case .openAccessibility:
            Permissions.requestAccessibility()
            card.close()
        case .openSettings:
            card.close()
            openSettings?()
        case .close:
            card.close()
        case .signIn(let p):
            card.close()
            CloudAccount.shared.signIn(p)
        case .save(let folderId):
            saveCurrent(folderId: folderId)
        case .saveToNewFolder:
            guard CloudAccount.shared.signedIn else { card.model.saveHint = L("Войдите, чтобы сохранять слова в закладки."); return }
            guard let name = FolderNamePrompt.ask(title: L("Новая папка"), initial: "") else { return }
            Task { @MainActor [weak self] in
                if let f = await SavedStore.shared.createFolder(name: name) { self?.saveCurrent(folderId: f.id) }
                else { self?.card.model.saveState = .failed(SavedStore.shared.errorText ?? L("Не удалось создать папку.")) }
            }
        }
    }

    private func openGoogle(_ text: String) {
        guard let url = SearchURLBuilder.url(template: SearchTemplatePreset.current(settings.searchTemplate), text: text, language: settings.effectiveAnswerLanguage)
        else { return }
        NSWorkspace.shared.open(url)
    }

    private func showDiagnostic(_ outcome: ExtractionOutcome, source: InvocationSource, anchor: CGRect) {
        var lines = [LF("Источник: %@", source.title)]
        switch outcome {
        case .text(let t):
            lines.append(LF("Приложение: %@", t.app.name))
            lines.append(LF("Найдено: «%@» — %@", t.text, t.kind.title))
            lines.append(LF("Способ: %@", t.method))
        default:
            lines.append(outcome.summary)
        }
        lines.append(L("Ничего не отправлено."))
        var ok = false
        if case .text = outcome { ok = true }
        card.model.present(title: ok ? L("Проверка: вызов получен ✓") : L("Проверка: вызов получен, текста нет"),
                           subtitle: "", state: .diagnostic(lines.joined(separator: "\n")))
        let a: CGRect
        if case .text(let t) = outcome { a = self.anchor(for: t, fallback: anchor) } else { a = anchor }
        card.show(anchor: a)
        if case .text(let t) = outcome, let r = highlightRect(for: t) { highlighter.show(r) }
    }

    private func shortTitle(_ s: String) -> String {
        let n = SearchURLBuilder.normalize(s)
        return n.count > 120 ? String(n.prefix(120)) + "…" : n
    }

    private func message(for error: Error) -> String {
        if let e = error as? AnswerError { return e.errorDescription ?? L("Ошибка") }
        if let e = error as? URLError { return LF("Сетевая ошибка: %@", e.localizedDescription) }
        return error.localizedDescription
    }
}

/// Системные разрешения и настройки — только открываем нужные разделы, ничего не меняем скрыто.
enum Permissions {
    static func requestAccessibility() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
    }

    static func openInputMonitoring() {
        _ = CGRequestListenEventAccess()
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")
    }

    static func openTrackpad() {
        if !open("x-apple.systempreferences:com.apple.Trackpad-Settings.extension") {
            NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Library/PreferencePanes/Trackpad.prefPane"))
        }
    }

    @discardableResult
    static func open(_ s: String) -> Bool {
        guard let u = URL(string: s) else { return false }
        return NSWorkspace.shared.open(u)
    }

    /// Только чтение: перенесён ли «Поиск и детекторы данных» на касание тремя пальцами.
    static var lookUpMovedToThreeFingerTap: Bool {
        let domains = ["com.apple.AppleMultitouchTrackpad", "com.apple.driver.AppleBluetoothMultitouch.trackpad"]
        return domains.contains { UserDefaults(suiteName: $0)?.integer(forKey: "TrackpadThreeFingerTapGesture") == 2 }
    }

    static var forceClickEnabled: Bool {
        let global = UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)
        return (global?["com.apple.trackpad.forceClick"] as? Bool) ?? true
    }
}
