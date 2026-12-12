import AppKit
import Combine

enum InvocationSource: String {
    case hotkey = "сочетание клавиш (или BetterTouchTool)"
    case forceClick = "сильное нажатие (встроенное)"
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
    private let sequencer = RequestSequencer()

    private var current: ExtractedText?
    private var pendingSelection: ExtractedText?
    private var currentAnchor: CGRect = .zero
    private var lastTask: AnswerTask = .auto

    var openSettings: (() -> Void)?

    init() {
        card.model.onAction = { [weak self] action in self?.handle(action) }
        card.onClose = { [weak self] in
            self?.sequencer.cancel()
            self?.highlighter.hide()
        }
    }

    private var primaryHeight: CGFloat { NSScreen.screens.first?.frame.height ?? 0 }

    func invoke(source: InvocationSource) {
        // Координаты и приложение фиксируем сразу, до появления своего окна.
        let mouse = NSEvent.mouseLocation
        let axPoint = CoordinateConverter.axPoint(fromCocoa: mouse, primaryScreenHeight: primaryHeight)
        let pointerAnchor = CGRect(x: mouse.x - 2, y: mouse.y - 12, width: 4, height: 24)

        if settings.paused && !diagnostics.isTesting { return }

        // Новый вызов отменяет предыдущую задачу.
        sequencer.cancel()
        highlighter.hide()
        pendingSelection = nil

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
            card.model.present(title: "Нужен доступ «Универсальный доступ»",
                               subtitle: "",
                               state: .permission)
            card.show(anchor: pointerAnchor)
        case .ownApp, .excluded:
            card.close()
        case .secureField:
            card.model.present(title: "Защищённое поле", subtitle: "",
                               state: .info("Force Click Manager не читает поля паролей."))
            card.show(anchor: pointerAnchor)
        case .nothing:
            card.model.present(title: "Текст не найден", subtitle: "",
                               state: .info("Выделите текст и повторите вызов."))
            card.show(anchor: pointerAnchor)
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
        let language = settings.answerLanguage
        let text = t.text
        sequencer.run({
            try await client.answer(task: task, text: text, context: context, language: language)
        }, apply: { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let answer):
                self.card.model.state = .answer(answer)
            case .failure(let error):
                let retry = (error as? AnswerError)?.canRetry ?? true
                self.card.model.state = .error(self.message(for: error), retry: retry)
            }
        })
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
        }
    }

    private func openGoogle(_ text: String) {
        guard let url = SearchURLBuilder.url(template: settings.searchTemplate, text: text, language: settings.answerLanguage)
        else { return }
        NSWorkspace.shared.open(url)
    }

    private func showDiagnostic(_ outcome: ExtractionOutcome, source: InvocationSource, anchor: CGRect) {
        var lines = ["Источник: \(source.rawValue)"]
        switch outcome {
        case .text(let t):
            lines.append("Приложение: \(t.app.name)")
            lines.append("Найдено: «\(t.text)» — \(t.kind.rawValue)")
            lines.append("Способ: \(t.method)")
        default:
            lines.append(outcome.summary)
        }
        lines.append("Ничего не отправлено.")
        var ok = false
        if case .text = outcome { ok = true }
        card.model.present(title: ok ? "Проверка: вызов получен ✓" : "Проверка: вызов получен, текста нет",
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
        if let e = error as? AnswerError { return e.errorDescription ?? "Ошибка" }
        if let e = error as? URLError { return "Сетевая ошибка: \(e.localizedDescription)" }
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
