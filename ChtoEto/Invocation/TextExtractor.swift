import AppKit
import ApplicationServices

struct AppInfo: Equatable {
    let name: String
    let bundleID: String?
    let pid: pid_t

    init(pid: pid_t) {
        self.pid = pid
        let app = NSRunningApplication(processIdentifier: pid)
        name = app?.localizedName ?? "Приложение"
        bundleID = app?.bundleIdentifier
    }
}

enum FragmentKind: String {
    case word = "слово под указателем"
    case selection = "выделение под указателем"
    case selectionUnverified = "выделение (положение не проверено)"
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
        case .text(let t): return "«\(t.text)» — \(t.kind.rawValue), \(t.app.name), способ: \(t.method)"
        case .selectionUnverified(let t): return "Только выделение «\(t.text)» в \(t.app.name) — нужно подтвердить"
        case .nothing(let r, let app): return "Текст не найден\(app.map { " в \($0.name)" } ?? ""): \(r)"
        case .secureField(let a): return "Защищённое поле в \(a.name) — пропущено"
        case .excluded(let a): return "\(a.name) в списке исключений — пропущено"
        case .ownApp: return "Указатель над окном «Что это?» — наведите на текст в другом приложении"
        case .noPermission: return "Нет доступа к Accessibility"
        }
    }
}

/// Получение текста под указателем через macOS Accessibility API.
/// Не делает снимков экрана и не трогает буфер обмена. Читает только небольшое окно текста вокруг указателя.
final class TextExtractor {
    static let windowRadius = 300
    static let maxSelection = 2000

    private let systemWide = AXUIElementCreateSystemWide()

    init() {
        AXUIElementSetMessagingTimeout(systemWide, 0.6)
    }

    func extract(atAX point: CGPoint, excluded: Set<String>) -> ExtractionOutcome {
        guard AXIsProcessTrusted() else { return .noPermission }

        var hit: AXUIElement?
        let err = AXUIElementCopyElementAtPosition(systemWide, Float(point.x), Float(point.y), &hit)
        guard err == .success, let element = hit else {
            return .nothing(reason: "Под указателем нет доступного элемента (код \(err.rawValue)).", app: nil)
        }
        var pid: pid_t = 0
        AXUIElementGetPid(element, &pid)
        if pid == getpid() { return .ownApp }
        let app = AppInfo(pid: pid)
        if let b = app.bundleID, excluded.contains(b) { return .excluded(app) }
        if isSecure(element) { return .secureField(app) }

        if let r = extractStandard(element, point, app) { return r }
        if let r = extractWebKit(element, point, app) { return r }

        // Chromium и Electron строят дерево доступности только по запросу.
        enableManualAccessibility(pid: pid)

        if let sel = selectionInSameWindow(element: element, pid: pid, app: app) {
            return .selectionUnverified(sel)
        }
        return .nothing(reason: "Приложение не сообщает текст в этом месте.", app: app)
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
            return .nothing(reason: "Указатель не над словом.", app: app)
        }

        let total = attr(el, "AXNumberOfCharacters") as? Int
        let start = max(0, idx - Self.windowRadius)
        var end = idx + Self.windowRadius
        if let total { end = min(end, total) }
        guard end > start else { return .nothing(reason: "Пустой текст.", app: app) }

        var window = string(el, CFRange(location: start, length: end - start))
        var windowStart = start
        if window == nil, let v = attr(el, "AXValue") as? String, (v as NSString).length <= 5000 {
            window = v
            windowStart = 0
        }
        guard let text = window else { return .nothing(reason: "Приложение не отдаёт текст элемента.", app: app) }

        guard let match = WordFinder.word(in: text, at: idx - windowStart) else {
            return .nothing(reason: "Под указателем нет слова.", app: app)
        }
        let global = CFRange(location: windowStart + match.range.location, length: match.range.length)
        return .text(ExtractedText(
            text: match.text, kind: .word,
            anchorAX: bounds(el, global),
            sentence: SentenceFinder.sentence(in: text, containing: match.range),
            app: app, method: "AXRangeForPosition"))
    }

    // MARK: - WebKit (Safari, Почта, веб-вью) через текстовые маркеры

    private func extractWebKit(_ el: AXUIElement, _ point: CGPoint, _ app: AppInfo) -> ExtractionOutcome? {
        let host = webArea(from: el) ?? el
        var pt = point
        guard let ptValue = AXValueCreate(.cgPoint, &pt) else { return nil }
        guard let marker = param(el, "AXTextMarkerForPosition", ptValue) ?? param(host, "AXTextMarkerForPosition", ptValue)
        else { return nil }

        // Выделение: проверяем, лежит ли маркер между началом и концом выделения.
        if let selRange = attr(host, "AXSelectedTextMarkerRange"),
           let selText = param(host, "AXStringForTextMarkerRange", selRange) as? String,
           !selText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           let sStart = param(host, "AXStartTextMarkerForTextMarkerRange", selRange),
           let sEnd = param(host, "AXEndTextMarkerForTextMarkerRange", selRange) {
            let a = length(host, sStart, marker)
            let b = length(host, marker, sEnd)
            let total = (selText as NSString).length
            if let a, let b, SelectionPolicy.pointIsBetween(startToPoint: a, pointToEnd: b, startToEnd: total) {
                var t = selText.trimmingCharacters(in: .whitespacesAndNewlines)
                if t.count > Self.maxSelection { t = String(t.prefix(Self.maxSelection)) }
                return .text(ExtractedText(text: t, kind: .selection,
                                           anchorAX: rect(param(host, "AXBoundsForTextMarkerRange", selRange)),
                                           sentence: nil, app: app, method: "WebKit: выделение"))
            }
        }

        // Указатель над текстом? Проверяем по границам символа под маркером.
        if let next = param(host, "AXNextTextMarkerForTextMarker", marker),
           let charRange = param(host, "AXTextMarkerRangeForUnorderedTextMarkers", [marker, next] as CFArray),
           let b = rect(param(host, "AXBoundsForTextMarkerRange", charRange)), b.width > 0, b.height > 0,
           !b.insetBy(dx: -6, dy: -4).contains(point) {
            return .nothing(reason: "Указатель не над словом.", app: app)
        }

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
                    app: app, method: "WebKit: \(unit)"))
            }
        }
        return .nothing(reason: "Под указателем нет слова.", app: app)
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

    private func enableManualAccessibility(pid: pid_t) {
        let appEl = AXUIElementCreateApplication(pid)
        AXUIElementSetAttributeValue(appEl, "AXManualAccessibility" as CFString, kCFBooleanTrue)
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

    private func rect(_ ref: CFTypeRef?) -> CGRect? {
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
