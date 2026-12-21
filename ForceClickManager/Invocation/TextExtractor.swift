import AppKit
import ApplicationServices

struct AppInfo: Equatable {
    let name: String
    let bundleID: String?
    let pid: pid_t

    init(pid: pid_t) {
        self.pid = pid
        let app = NSRunningApplication(processIdentifier: pid)
        name = app?.localizedName ?? L("Приложение")
        bundleID = app?.bundleIdentifier
    }
}

enum FragmentKind: String {
    case word = "слово под указателем"
    case selection = "выделение под указателем"
    case selectionUnverified = "выделение (положение не проверено)"

    var title: String { L(rawValue) }
}

struct ExtractedText {
    let text: String
    let kind: FragmentKind
    /// Границы слова/выделения в координатах Accessibility, если приложение их сообщило.
    let anchorAX: CGRect?
    /// Предложение вокруг слова (только для режима с контекстом).
    let sentence: String?
    let app: AppInfo
    let method: String
    /// Текст вокруг слова (строка, предложение или окно ±300 символов) и положение слова в нём, UTF-16.
    /// Нужны, чтобы распознать «$49», «72°F» или адрес целиком, когда указатель стоит на одном слове.
    var context: String? = nil
    var rangeInContext: NSRange? = nil
    /// Адрес ссылки, если указатель над ссылкой (AXLink → AXURL).
    var linkURL: URL? = nil
    /// Границы любого фрагмента контекста (UTF-16) в координатах Accessibility — чтобы подсветить
    /// «1 200 руб.» или «Большая Пироговская улица, 27» целиком, а не только слово под пальцем.
    var contextBounds: ((NSRange) -> CGRect?)? = nil
    /// Границы фрагмента построчно — для адреса или суммы, перенесённых на следующую строку.
    var contextLineRects: ((NSRange) -> [CGRect])? = nil
}

enum ExtractionOutcome {
    case text(ExtractedText)
    /// Приложение отдаёт только выделение, а проверить, что указатель над ним, нельзя.
    case selectionUnverified(ExtractedText)
    case nothing(reason: String, app: AppInfo?)
    case secureField(AppInfo)
    case excluded(AppInfo)
    case ownApp
    case noPermission

    var summary: String {
        switch self {
        case .text(let t): return LF("«%@» — %@, %@, способ: %@", t.text, t.kind.title, t.app.name, t.method)
        case .selectionUnverified(let t): return LF("Только выделение «%@» в %@ — нужно подтвердить", t.text, t.app.name)
        case .nothing(let r, let app): return app.map { LF("Текст не найден в %@: %@", $0.name, L(r)) } ?? LF("Текст не найден: %@", L(r))
        case .secureField(let a): return LF("Защищённое поле в %@ — пропущено", a.name)
        case .excluded(let a): return LF("%@ в списке исключений — пропущено", a.name)
        case .ownApp: return L("Указатель над окном Force Click Manager — наведите на текст в другом приложении")
        case .noPermission: return L("Нет доступа к Accessibility")
        }
    }
}

/// Получение текста под указателем через macOS Accessibility API.
/// Не делает снимков экрана и не трогает буфер обмена. Читает только небольшое окно текста вокруг указателя.
final class TextExtractor {
    static let windowRadius = 300
    static let maxSelection = PromptBuilder.maxTextLength

    private let systemWide = AXUIElementCreateSystemWide()

    init() {
        AXUIElementSetMessagingTimeout(systemWide, 0.6)
    }

    /// Отладка для QA-отчёта: роли и имена атрибутов элемента (без текста).
    private(set) var lastDebug = ""
    private var accessibilityEnabledPids = Set<pid_t>()

    static let chromiumBrowsers: Set<String> = [
        "com.google.Chrome", "com.google.Chrome.beta", "com.google.Chrome.canary", "com.brave.Browser",
        "com.microsoft.edgemac", "company.thebrowser.Browser", "com.operasoftware.Opera",
        "ru.yandex.desktop.yandex-browser", "com.vivaldi.Vivaldi", "org.chromium.Chromium",
    ]

    func extract(atAX point: CGPoint, excluded: Set<String>) -> ExtractionOutcome {
        let first = extractOnce(atAX: point, excluded: excluded)
        guard case .nothing(_, let app?) = first, !accessibilityEnabledPids.contains(app.pid) else { return first }
        // Chromium и Electron (Claude, Chrome, VS Code…) строят дерево доступности только по запросу.
        // Включаем его один раз для процесса и повторяем попытку.
        enableAccessibility(for: app)
        usleep(300_000)
        return extractOnce(atAX: point, excluded: excluded)
    }

    /// Выделенный текст в активном приложении — где бы ни был указатель (для сочетания клавиш).
    /// Работает и там, где своё контекстное меню без «Служб»: Claude, Slack, VS Code и другие приложения на Electron.
    func focusedSelection(excluded: Set<String>) -> ExtractedText? {
        guard AXIsProcessTrusted(), let front = NSWorkspace.shared.frontmostApplication else { return nil }
        let pid = front.processIdentifier
        guard pid != getpid() else { return nil }
        let app = AppInfo(pid: pid)
        if let b = app.bundleID, excluded.contains(b) { return nil }
        if let t = selectionOfFocused(pid: pid, app: app) { return t }
        guard !accessibilityEnabledPids.contains(pid) else { return nil }
        enableAccessibility(for: app)
        usleep(300_000)
        return selectionOfFocused(pid: pid, app: app)
    }

    private func selectionOfFocused(pid: pid_t, app: AppInfo) -> ExtractedText? {
        let appEl = AXUIElementCreateApplication(pid)
        guard let ref = attr(appEl, "AXFocusedUIElement"), CFGetTypeID(ref) == AXUIElementGetTypeID() else { return nil }
        let focused = ref as! AXUIElement
        if isSecure(focused) { return nil }
        var text = attr(focused, "AXSelectedText") as? String
        if (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            // Веб-содержимое (Safari, Chrome, Electron): выделение — диапазон текстовых маркеров в веб-области.
            let host = webArea(from: focused) ?? focused
            if let range = attr(host, "AXSelectedTextMarkerRange") {
                text = param(host, "AXStringForTextMarkerRange", range) as? String
            }
        }
        guard var t = text?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        if t.count > Self.maxSelection { t = String(t.prefix(Self.maxSelection)) }
        return ExtractedText(text: t, kind: .selection, anchorAX: nil, sentence: nil, app: app, method: "AXSelectedText (focused)")
    }

    private func enableAccessibility(for app: AppInfo) {
        accessibilityEnabledPids.insert(app.pid)
        let appEl = AXUIElementCreateApplication(app.pid)
        AXUIElementSetAttributeValue(appEl, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        if let b = app.bundleID, Self.chromiumBrowsers.contains(b) {
            AXUIElementSetAttributeValue(appEl, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
        }
    }

    private func extractOnce(atAX point: CGPoint, excluded: Set<String>) -> ExtractionOutcome {
        let result = extractCore(atAX: point, excluded: excluded)
        guard let link = lastLink else { return result }
        switch result {
        case .text(var t):
            t.linkURL = link.url
            return .text(t)
        case .nothing(_, let app?):
            // Ссылка без читаемого текста (картинка, иконка) — всё равно показываем предпросмотр.
            return .text(ExtractedText(text: link.title ?? link.url.host ?? link.url.absoluteString, kind: .word,
                                       anchorAX: link.frame, sentence: nil, app: app, method: L("ссылка"), linkURL: link.url))
        default:
            return result
        }
    }

    private var lastLink: (url: URL, title: String?, frame: CGRect?)?

    /// Ссылка под указателем: поднимаемся по родителям до AXLink и берём её AXURL.
    private func link(from el: AXUIElement) -> (url: URL, title: String?, frame: CGRect?)? {
        var cur: AXUIElement? = el
        for _ in 0..<6 {
            guard let c = cur else { return nil }
            if (attr(c, "AXRole") as? String) == "AXLink", let raw = attr(c, "AXURL") {
                let url: URL?
                if CFGetTypeID(raw) == CFURLGetTypeID() { url = (raw as! CFURL) as URL }
                else if let s = raw as? String { url = URL(string: s) }
                else { url = nil }
                guard let url else { return nil }
                let title = (attr(c, "AXTitle") as? String) ?? (attr(c, "AXDescription") as? String)
                var frame: CGRect?
                if let p = attr(c, "AXPosition"), let sz = attr(c, "AXSize") {
                    var pt = CGPoint.zero, size = CGSize.zero
                    if AXValueGetValue(p as! AXValue, .cgPoint, &pt), AXValueGetValue(sz as! AXValue, .cgSize, &size) {
                        frame = CGRect(origin: pt, size: size)
                    }
                }
                return (url, title?.isEmpty == false ? title : nil, frame)
            }
            cur = parent(c)
        }
        return nil
    }

    private func extractCore(atAX point: CGPoint, excluded: Set<String>) -> ExtractionOutcome {
        lastLink = nil
        lastDebug = ""
        guard AXIsProcessTrusted() else { return .noPermission }

        var hit: AXUIElement?
        let err = AXUIElementCopyElementAtPosition(systemWide, Float(point.x), Float(point.y), &hit)
        let element: AXUIElement
        if err == .success, let h = hit {
            element = h
        } else if let found = elementViaOwningApp(at: point) {
            // «Книги» и другие приложения, где текст рисует WebKit в отдельном процессе:
            // общесистемный поиск по координатам не находит элемент — спрашиваем само приложение.
            QAReport.write("ax-fallback: \(found.via) (системный поиск: код \(err.rawValue))")
            element = found.element
        } else {
            return .nothing(reason: LF("Под указателем нет доступного элемента (код %@).", err.rawValue), app: nil)
        }
        var pid: pid_t = 0
        AXUIElementGetPid(element, &pid)
        if pid == getpid() { return .ownApp }
        let app = AppInfo(pid: pid)
        if let b = app.bundleID, excluded.contains(b) { return .excluded(app) }
        if isSecure(element) { return .secureField(app) }
        lastLink = link(from: element)
        if QAReport.path != nil { lastDebug = "\(app.bundleID ?? "?") " + debugDescription(element) }

        var paramNames: CFArray?
        AXUIElementCopyParameterizedAttributeNames(element, &paramNames)
        let params = Set((paramNames as? [String]) ?? [])

        // AXRangeForPosition — только там, где приложение его заявляет (TextEdit, поля ввода).
        // Chromium отвечает на него и для обычного текста, но мусором — поэтому без заявки не спрашиваем.
        if params.contains("AXRangeForPosition"), let r = extractStandard(element, point, app) { return r }
        if let r = extractTextMarkers(element, point, app) { return r }
        if let r = extractByWordBounds(element, point, app) { return r }

        if let sel = selectionInSameWindow(element: element, pid: pid, app: app) {
            return .selectionUnverified(sel)
        }
        return .nothing(reason: L("Приложение не сообщает текст в этом месте."), app: app)
    }

    private func debugDescription(_ el: AXUIElement) -> String {
        var parts: [String] = []
        var cur: AXUIElement? = el
        for _ in 0..<3 {
            guard let c = cur else { break }
            var attrs: CFArray?
            var params: CFArray?
            AXUIElementCopyAttributeNames(c, &attrs)
            AXUIElementCopyParameterizedAttributeNames(c, &params)
            let role = (attr(c, "AXRole") as? String) ?? "?"
            let a = (attrs as? [String])?.joined(separator: ",") ?? "-"
            let p = (params as? [String])?.joined(separator: ",") ?? "-"
            parts.append("[\(role)] attrs=\(a) params=\(p)")
            cur = parent(c)
        }
        return parts.joined(separator: " <- ")
    }

    // MARK: - Обычные текстовые элементы (TextEdit, Заметки, Pages, Xcode…)

    private func extractStandard(_ el: AXUIElement, _ point: CGPoint, _ app: AppInfo) -> ExtractionOutcome? {
        var pt = point
        guard let ptValue = AXValueCreate(.cgPoint, &pt),
              let rangeRef = param(el, "AXRangeForPosition", ptValue),
              let charRange = rangeValue(rangeRef), charRange.location >= 0
        else { return nil }
        let idx = charRange.location

        // Выделение, если указатель внутри него
        if let sel = rangeValue(attr(el, "AXSelectedTextRange")),
           SelectionPolicy.pointerIsInsideSelection(
               selection: NSRange(location: sel.location, length: sel.length), characterIndex: idx) {
            let len = min(sel.length, Self.maxSelection)
            let text = string(el, CFRange(location: sel.location, length: len)) ?? (attr(el, "AXSelectedText") as? String) ?? ""
            let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !clean.isEmpty {
                return .text(ExtractedText(text: clean, kind: .selection,
                                           anchorAX: bounds(el, CFRange(location: sel.location, length: len)),
                                           sentence: nil, app: app, method: "AXSelectedTextRange"))
            }
        }

        // Указатель правее конца строки: AXRangeForPosition возвращает ближайший символ — проверяем, что он под указателем.
        if let b = bounds(el, CFRange(location: idx, length: 1)), b.width > 0, b.height > 0,
           !b.insetBy(dx: -4, dy: -3).contains(point) {
            return .nothing(reason: L("Указатель не над словом."), app: app)
        }

        let total = attr(el, "AXNumberOfCharacters") as? Int
        let start = max(0, idx - Self.windowRadius)
        var end = idx + Self.windowRadius
        if let total { end = min(end, total) }
        guard end > start else { return nil }

        var window = string(el, CFRange(location: start, length: end - start))
        var windowStart = start
        if window == nil, let v = attr(el, "AXValue") as? String, (v as NSString).length <= 5000 {
            window = v
            windowStart = 0
        }
        guard let text = window else { return nil }

        guard let match = WordFinder.word(in: text, at: idx - windowStart) else {
            return .nothing(reason: L("Под указателем нет слова."), app: app)
        }
        let global = CFRange(location: windowStart + match.range.location, length: match.range.length)
        return .text(ExtractedText(
            text: match.text, kind: .word,
            anchorAX: bounds(el, global),
            sentence: SentenceFinder.sentence(in: text, containing: match.range),
            app: app, method: "AXRangeForPosition", context: text, rangeInContext: match.range,
            contextBounds: { [weak self] r in self?.bounds(el, CFRange(location: windowStart + r.location, length: r.length)) },
            contextLineRects: { [weak self] r in
                LineGrouping.lines(LineGrouping.tokens(in: text, range: r).compactMap {
                    self?.bounds(el, CFRange(location: windowStart + $0.location, length: $0.length))
                })
            }))
    }

    // MARK: - Веб-содержимое: WebKit (Safari, Почта) и Chromium/Electron (Chrome, Claude, VS Code)

    private func extractTextMarkers(_ el: AXUIElement, _ point: CGPoint, _ app: AppInfo) -> ExtractionOutcome? {
        let host = webArea(from: el) ?? el
        var pt = point
        guard let ptValue = AXValueCreate(.cgPoint, &pt) else { return nil }
        guard let marker = param(el, "AXTextMarkerForPosition", ptValue) ?? param(host, "AXTextMarkerForPosition", ptValue)
        else { return nil }

        // Выделение: указатель внутри него?
        if let selRange = attr(host, "AXSelectedTextMarkerRange"),
           let selText = param(host, "AXStringForTextMarkerRange", selRange) as? String,
           !selText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            var byMarkers: Bool?
            if let sStart = param(host, "AXStartTextMarkerForTextMarkerRange", selRange),
               let sEnd = param(host, "AXEndTextMarkerForTextMarkerRange", selRange),
               let a = length(host, sStart, marker), let b = length(host, marker, sEnd) {
                byMarkers = SelectionPolicy.pointIsBetween(startToPoint: a, pointToEnd: b, startToEnd: (selText as NSString).length)
            }
            // Chromium и Electron (Claude, Slack…) не всегда умеют брать начало и конец диапазона или считают длину неверно —
            // тогда проверяем по прямоугольнику выделения.
            var byRect: Bool?
            if byMarkers != true, let r = rect(param(host, "AXBoundsForTextMarkerRange", selRange)), !r.isEmpty {
                byRect = r.insetBy(dx: -2, dy: -2).contains(point)
            }
            let inside = byMarkers == true || byRect == true
            QAReport.write("selection: length=\((selText as NSString).length) markers=\(byMarkers.map { "\($0)" } ?? "-") rect=\(byRect.map { "\($0)" } ?? "-")")
            if inside {
                var t = selText.trimmingCharacters(in: .whitespacesAndNewlines)
                if t.count > Self.maxSelection { t = String(t.prefix(Self.maxSelection)) }
                return .text(ExtractedText(text: t, kind: .selection,
                                           anchorAX: rect(param(host, "AXBoundsForTextMarkerRange", selRange)),
                                           sentence: nil, app: app, method: L("текстовые маркеры: выделение")))
            }
        }

        // Указатель над текстом? Проверяем по границам символа под маркером — с запасом:
        // у Chromium границы символа бывают неточными, а отбрасывать слово под указателем хуже, чем взять соседнее.
        if let next = param(host, "AXNextTextMarkerForTextMarker", marker),
           let charRange = param(host, "AXTextMarkerRangeForUnorderedTextMarkers", [marker, next] as CFArray),
           let b = rect(param(host, "AXBoundsForTextMarkerRange", charRange)), b.width > 0, b.height > 0 {
            QAReport.write("marker char bounds=\(b) point=\(point)")
            if !b.insetBy(dx: -30, dy: -20).contains(point) {
                return .nothing(reason: L("Указатель не над словом."), app: app)
            }
        }

        // Фрагмент вокруг маркера: предложение → абзац → строка.
        // Начало и конец берём функциями Previous…Start / Next…End — их понимают и WebKit, и Chromium.
        let units: [(String, String, String)] = [
            ("AXPreviousSentenceStartTextMarkerForTextMarker", "AXNextSentenceEndTextMarkerForTextMarker", L("предложение")),
            ("AXPreviousParagraphStartTextMarkerForTextMarker", "AXNextParagraphEndTextMarkerForTextMarker", L("абзац")),
            ("AXPreviousLineStartTextMarkerForTextMarker", "AXNextLineEndTextMarkerForTextMarker", L("строка")),
        ]
        for (startName, endName, label) in units {
            let start = param(host, startName, marker)
            let end = param(host, endName, marker)
            if QAReport.path != nil {
                let t = start.flatMap { a in end.flatMap { b in param(host, "AXTextMarkerRangeForUnorderedTextMarkers", [a, b] as CFArray) } }
                    .flatMap { param(host, "AXStringForTextMarkerRange", $0) as? String }
                let off = start.flatMap { length(host, $0, marker) }
                QAReport.write("markers \(label): start=\(start != nil) end=\(end != nil) len=\((t as NSString?)?.length ?? -1) offset=\(off ?? -1)")
            }
            guard let start, let end,
                  let range = param(host, "AXTextMarkerRangeForUnorderedTextMarkers", [start, end] as CFArray),
                  let text = param(host, "AXStringForTextMarkerRange", range) as? String, !text.isEmpty,
                  let offset = length(host, start, marker), offset <= (text as NSString).length
            else { continue }
            if let match = WordFinder.word(in: text, at: offset) {
                // Диапазоны маркеров считаем один раз: при прокрутке их границы запрашиваются много раз подряд.
                var cache: [NSRange: CFTypeRef] = [:]
                var failed = Set<NSRange>()
                let boundsFor: (NSRange) -> CGRect? = { [weak self] r in
                    guard let self, !failed.contains(r) else { return nil }
                    if cache[r] == nil {
                        guard let mr = self.markerRange(host: host, marker: marker, offset: offset, target: r, in: text) else {
                            failed.insert(r); return nil
                        }
                        cache[r] = mr
                    }
                    return cache[r].flatMap { self.rect(self.param(host, "AXBoundsForTextMarkerRange", $0)) }
                }
                return .text(ExtractedText(
                    text: match.text, kind: .word,
                    anchorAX: boundsFor(match.range),
                    sentence: SentenceFinder.sentence(in: text, containing: match.range),
                    app: app, method: LF("текстовые маркеры: %@", label), context: text, rangeInContext: match.range,
                    contextBounds: boundsFor,
                    contextLineRects: { [weak self] r in
                        self?.markerLineRects(host: host, marker: marker, offset: offset, target: r, in: text) ?? []
                    }))
            }
        }

        // Старый путь WebKit: диапазон единицы + его начало.
        for unit in ["AXSentenceTextMarkerRangeForTextMarker", "AXParagraphTextMarkerRangeForTextMarker", "AXLineTextMarkerRangeForTextMarker"] {
            guard let range = param(host, unit, marker),
                  let text = param(host, "AXStringForTextMarkerRange", range) as? String, !text.isEmpty,
                  let start = param(host, "AXStartTextMarkerForTextMarkerRange", range),
                  let offset = length(host, start, marker)
            else { continue }
            if let match = WordFinder.word(in: text, at: offset) {
                return .text(ExtractedText(
                    text: match.text, kind: .word, anchorAX: nil,
                    sentence: SentenceFinder.sentence(in: text, containing: match.range),
                    app: app, method: "WebKit: \(unit)", context: text, rangeInContext: match.range))
            }
        }
        QAReport.write("markers: слово не найдено ни в одной единице текста")
        return nil
    }

    // MARK: - Запасной путь: перебор границ слов (AXBoundsForRange)

    private func extractByWordBounds(_ el: AXUIElement, _ point: CGPoint, _ app: AppInfo) -> ExtractionOutcome? {
        guard let value = attr(el, "AXValue") as? String else { return nil }
        let ns = value as NSString
        guard ns.length > 0, ns.length <= 4000, bounds(el, CFRange(location: 0, length: 1)) != nil else { return nil }
        var found: NSRange?
        var count = 0
        ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length), options: .byWords) { _, r, _, stop in
            count += 1
            if count > 500 { stop.pointee = true; return }
            if let b = self.bounds(el, CFRange(location: r.location, length: r.length)),
               b.insetBy(dx: -1, dy: -2).contains(point) {
                found = r
                stop.pointee = true
            }
        }
        guard let r = found, let match = WordFinder.word(in: value, at: r.location) else { return nil }
        // Соседние куски текста того же абзаца: «<b>1200</b> евро», «ул. Ленина, <span>д. 5</span>».
        let joined = joinWithNeighbours(el, value: value)
        let ownRange = NSRange(location: match.range.location + joined.ownOffset, length: match.range.length)
        let segments = joined.segments
        let boundsIn: (NSRange) -> CGRect? = { [weak self] r in
            guard let self else { return nil }
            var u: CGRect?
            for seg in segments {
                let i = NSIntersectionRange(r, NSRange(location: seg.offset, length: seg.length))
                guard i.length > 0, let b = self.bounds(seg.el, CFRange(location: i.location - seg.offset, length: i.length)) else { continue }
                u = u.map { $0.union(b) } ?? b
            }
            return u
        }
        let ctx = joined.text
        return .text(ExtractedText(
            text: match.text, kind: .word,
            anchorAX: bounds(el, CFRange(location: match.range.location, length: match.range.length)),
            sentence: SentenceFinder.sentence(in: ctx, containing: ownRange),
            app: app, method: L("AXBoundsForRange (перебор слов)") + (segments.count > 1 ? LF(" +%@ соседних", segments.count - 1) : ""),
            context: ctx, rangeInContext: ownRange,
            contextBounds: boundsIn,
            contextLineRects: { r in LineGrouping.lines(LineGrouping.tokens(in: ctx, range: r).compactMap(boundsIn)) }))
    }

    private struct Segment { let el: AXUIElement; let offset: Int; let length: Int }

    /// Склеивает текст элемента с соседними текстовыми элементами того же родителя (до 3 с каждой стороны, ≤ 800 символов).
    /// Между кусками на разных строках без пробела ставим перевод строки, чтобы не склеить слова.
    private func joinWithNeighbours(_ el: AXUIElement, value: String) -> (text: String, segments: [Segment], ownOffset: Int) {
        let own = [Segment(el: el, offset: 0, length: (value as NSString).length)]
        guard let p = parent(el), let kids = attr(p, "AXChildren") as? [AXUIElement], kids.count > 1,
              let idx = kids.firstIndex(where: { CFEqual($0, el) }) else { return (value, own, 0) }
        func text(_ e: AXUIElement) -> String? {
            guard (attr(e, "AXRole") as? String) == "AXStaticText", let v = attr(e, "AXValue") as? String, !v.isEmpty else { return nil }
            return v
        }
        var before: [(AXUIElement, String)] = []
        var total = (value as NSString).length
        var i = idx - 1
        while i >= 0, before.count < 3, let v = text(kids[i]), total + (v as NSString).length <= 800 {
            before.insert((kids[i], v), at: 0); total += (v as NSString).length; i -= 1
        }
        var after: [(AXUIElement, String)] = []
        i = idx + 1
        while i < kids.count, after.count < 3, let v = text(kids[i]), total + (v as NSString).length <= 800 {
            after.append((kids[i], v)); total += (v as NSString).length; i += 1
        }
        guard !before.isEmpty || !after.isEmpty else { return (value, own, 0) }
        var out = ""
        var segs: [Segment] = []
        var ownOffset = 0
        var prev: (AXUIElement, String)?
        for (e, v) in before + [(el, value)] + after {
            if let (pe, pv) = prev {
                let needsBreak: Bool = {
                    if pv.last?.isWhitespace == true || v.first?.isWhitespace == true { return false }
                    let pl = (pv as NSString).length
                    guard let a = bounds(pe, CFRange(location: pl - 1, length: 1)), let b = bounds(e, CFRange(location: 0, length: 1)) else { return true }
                    return abs(a.midY - b.midY) > max(a.height, b.height) * 0.5
                }()
                if needsBreak { out += "\n" }
            }
            let off = (out as NSString).length
            if CFEqual(e, el) { ownOffset = off }
            segs.append(Segment(el: e, offset: off, length: (v as NSString).length))
            out += v
            prev = (e, v)
        }
        return (out, segs, ownOffset)
    }

    /// Построчные границы фрагмента в веб-содержимом: один проход маркерами от начала до конца фрагмента.
    private func markerLineRects(host: AXUIElement, marker: CFTypeRef, offset: Int, target: NSRange, in text: String) -> [CGRect] {
        let back = offset - target.location
        guard back >= 0, back + target.length <= 400 else { return [] }
        var cur = marker
        for _ in 0..<back {
            guard let p = param(host, "AXPreviousTextMarkerForTextMarker", cur) else { return [] }
            cur = p
        }
        var pos = target.location
        var rects: [CGRect] = []
        func step(_ n: Int) -> Bool {
            for _ in 0..<max(0, n) {
                guard let nx = param(host, "AXNextTextMarkerForTextMarker", cur) else { return false }
                cur = nx
            }
            return true
        }
        for tok in LineGrouping.tokens(in: text, range: target) {
            guard step(tok.location - pos) else { break }
            let start = cur
            guard step(tok.length) else { break }
            pos = NSMaxRange(tok)
            if let r = param(host, "AXTextMarkerRangeForUnorderedTextMarkers", [start, cur] as CFArray),
               let b = rect(param(host, "AXBoundsForTextMarkerRange", r)) { rects.append(b) }
        }
        return LineGrouping.lines(rects)
    }

    /// Границы фрагмента в веб-содержимом: от маркера под указателем шагаем назад к началу фрагмента
    /// и вперёд к концу, затем сверяем текст диапазона с ожидаемым. При расхождении — без границ.
    private func markerRange(host: AXUIElement, marker: CFTypeRef, offset: Int, target: NSRange, in text: String) -> CFTypeRef? {
        let back = offset - target.location
        let fwd = NSMaxRange(target) - offset
        guard back >= 0, fwd >= 0, back + fwd <= 160 else { return nil }
        var s = marker
        for _ in 0..<back {
            guard let p = param(host, "AXPreviousTextMarkerForTextMarker", s) else { return nil }
            s = p
        }
        var e = marker
        for _ in 0..<fwd {
            guard let n = param(host, "AXNextTextMarkerForTextMarker", e) else { return nil }
            e = n
        }
        guard let r = param(host, "AXTextMarkerRangeForUnorderedTextMarkers", [s, e] as CFArray) else { return nil }
        let squash = { (x: String) in x.components(separatedBy: .whitespacesAndNewlines).joined() }
        let expected = squash((text as NSString).substring(with: target))
        if let got = (param(host, "AXStringForTextMarkerRange", r) as? String).map(squash), got != expected {
            QAReport.write("markerRange: текст диапазона не совпал (\((got as NSString).length) vs \((expected as NSString).length))")
            return nil
        }
        return r
    }

    /// Длина текста между двумя маркерами в UTF-16.
    private func length(_ host: AXUIElement, _ a: CFTypeRef, _ b: CFTypeRef) -> Int? {
        guard let r = param(host, "AXTextMarkerRangeForUnorderedTextMarkers", [a, b] as CFArray) else { return nil }
        if let s = param(host, "AXStringForTextMarkerRange", r) as? String { return (s as NSString).length }
        return param(host, "AXLengthForTextMarkerRange", r) as? Int
    }

    private func webArea(from el: AXUIElement) -> AXUIElement? {
        var cur: AXUIElement? = el
        for _ in 0..<40 {
            guard let c = cur else { return nil }
            if (attr(c, "AXRole") as? String) == "AXWebArea" { return c }
            cur = parent(c)
        }
        return nil
    }

    // MARK: - Запасной поиск элемента через приложение под указателем

    /// Окно под указателем → его приложение → элемент. Сначала поиск по координатам у самого приложения,
    /// потом то же после включения дерева доступности по запросу (AXManualAccessibility),
    /// потом обход окна в поисках веб-области с текстом (WebKit отвечает на текстовые маркеры по координатам).
    private func elementViaOwningApp(at point: CGPoint) -> (element: AXUIElement, via: String)? {
        guard let pid = windowOwnerPid(at: point), pid != getpid() else { return nil }
        let appEl = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appEl, 0.6)
        var hit: AXUIElement?
        if AXUIElementCopyElementAtPosition(appEl, Float(point.x), Float(point.y), &hit) == .success, let h = hit {
            return (h, "поиск у приложения")
        }
        AXUIElementSetAttributeValue(appEl, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        hit = nil
        if AXUIElementCopyElementAtPosition(appEl, Float(point.x), Float(point.y), &hit) == .success, let h = hit {
            return (h, "поиск у приложения после AXManualAccessibility")
        }
        if let web = webAreaContaining(point, in: appEl) {
            return (web, "веб-область окна")
        }
        return nil
    }

    /// Владелец самого верхнего обычного окна под точкой (координаты — как у Accessibility: от левого верхнего угла).
    func windowOwnerPid(at point: CGPoint) -> pid_t? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        else { return nil }
        let own = getpid()
        for w in list {
            guard (w[kCGWindowLayer as String] as? Int) == 0,
                  let pid = w[kCGWindowOwnerPID as String] as? pid_t, pid != own,
                  let b = w[kCGWindowBounds as String] as? [String: Any],
                  let r = CGRect(dictionaryRepresentation: b as CFDictionary), r.contains(point)
            else { continue }
            return pid
        }
        return nil
    }

    /// Обход окна под точкой: самая глубокая AXWebArea, внутри которой точка. Ограничен по числу элементов и времени.
    private func webAreaContaining(_ point: CGPoint, in appEl: AXUIElement) -> AXUIElement? {
        guard let windows = attr(appEl, "AXWindows") as? [AXUIElement] else { return nil }
        let deadline = Date().addingTimeInterval(0.35)
        var queue = windows.filter { frame(of: $0)?.contains(point) ?? false }
        var visited = 0
        var best: AXUIElement?
        while !queue.isEmpty, visited < 3000, Date() < deadline {
            let el = queue.removeFirst()
            visited += 1
            if (attr(el, "AXRole") as? String) == "AXWebArea" { best = el }
            guard let kids = attr(el, "AXChildren") as? [AXUIElement] else { continue }
            for k in kids {
                // Заходим только в элементы, которые накрывают точку (или без известной рамки).
                if let f = frame(of: k), !f.isEmpty, !f.contains(point) { continue }
                queue.append(k)
            }
        }
        QAReport.write("ax-fallback: обход окна — элементов \(visited), веб-область \(best == nil ? "не найдена" : "найдена")")
        return best
    }

    private func frame(of el: AXUIElement) -> CGRect? {
        guard let p = attr(el, "AXPosition"), let s = attr(el, "AXSize"),
              CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        var pt = CGPoint.zero
        var sz = CGSize.zero
        guard AXValueGetValue(p as! AXValue, .cgPoint, &pt), AXValueGetValue(s as! AXValue, .cgSize, &sz) else { return nil }
        return CGRect(origin: pt, size: sz)
    }

    // MARK: - Только выделение (в том же окне)

    private func selectionInSameWindow(element: AXUIElement, pid: pid_t, app: AppInfo) -> ExtractedText? {
        let appEl = AXUIElementCreateApplication(pid)
        guard let focusedRef = attr(appEl, "AXFocusedUIElement") else { return nil }
        let focused = focusedRef as! AXUIElement
        guard let fw = attr(focused, "AXWindow"), let hw = attr(element, "AXWindow"), CFEqual(fw, hw) else { return nil }
        guard let sel = attr(focused, "AXSelectedText") as? String else { return nil }
        var t = sel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        if t.count > Self.maxSelection { t = String(t.prefix(Self.maxSelection)) }
        return ExtractedText(text: t, kind: .selectionUnverified, anchorAX: nil, sentence: nil, app: app, method: "AXSelectedText")
    }

    // MARK: - Защищённые поля

    private func isSecure(_ el: AXUIElement) -> Bool {
        let role = attr(el, "AXRole") as? String
        let subrole = attr(el, "AXSubrole") as? String
        return role == "AXSecureTextField" || subrole == "AXSecureTextField"
    }

    // MARK: - Низкоуровневые помощники

    private func attr(_ el: AXUIElement, _ name: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(el, name as CFString, &v) == .success ? v : nil
    }

    private func param(_ el: AXUIElement, _ name: String, _ p: CFTypeRef) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyParameterizedAttributeValue(el, name as CFString, p, &v) == .success ? v : nil
    }

    private func parent(_ el: AXUIElement) -> AXUIElement? {
        guard let p = attr(el, "AXParent") else { return nil }
        return (p as! AXUIElement)
    }

    private func rangeValue(_ ref: CFTypeRef?) -> CFRange? {
        guard let ref, CFGetTypeID(ref) == AXValueGetTypeID() else { return nil }
        var r = CFRange()
        return AXValueGetValue(ref as! AXValue, .cfRange, &r) ? r : nil
    }

    fileprivate func rect(_ ref: CFTypeRef?) -> CGRect? {
        guard let ref, CFGetTypeID(ref) == AXValueGetTypeID() else { return nil }
        var r = CGRect.zero
        return AXValueGetValue(ref as! AXValue, .cgRect, &r) ? r : nil
    }

    private func string(_ el: AXUIElement, _ range: CFRange) -> String? {
        var r = range
        guard let v = AXValueCreate(.cfRange, &r) else { return nil }
        return param(el, "AXStringForRange", v) as? String
    }

    private func bounds(_ el: AXUIElement, _ range: CFRange) -> CGRect? {
        var r = range
        guard let v = AXValueCreate(.cfRange, &r), let b = rect(param(el, "AXBoundsForRange", v)),
              b.width > 0 || b.height > 0 else { return nil }
        return b
    }
}
