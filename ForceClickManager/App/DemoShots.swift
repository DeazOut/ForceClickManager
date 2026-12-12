import AppKit
import ApplicationServices

/// Скриншоты для README одной командой:
///   open -a "/Applications/Force Click Manager.app" --args --demo-screenshots <папка> [--demo-language en]
///
/// Открывает в TextEdit документ с примерами, по очереди вызывает карточки (как при сильном нажатии на слово),
/// ждёт загрузки и снимает область экрана с карточкой. Язык и валюта меняются только на время съёмки,
/// настройки не сохраняются. Нужно разрешение «Запись экрана» — без него запрашивает его и ничего не снимает.
@MainActor
final class DemoShots {
    private struct Sample {
        let name: String
        let line: String
        let word: String
        let wait: Double
    }

    // Порядок строк важен: высоким карточкам (ссылка, карта) нужно место под строкой.
    private let samples: [Sample] = [
        Sample(name: "link", line: "Read more: https://www.swift.org/about/", word: "swift", wait: 7),
        Sample(name: "address", line: "Our new office: 1 Infinite Loop, Cupertino, CA 95014", word: "Infinite", wait: 5),
        Sample(name: "answer", line: "Serendipity is my favorite English word.", word: "Serendipity", wait: 12),
        Sample(name: "currency", line: "The jacket is $149 today, shipping included.", word: "149", wait: 5),
        Sample(name: "units", line: "Speed limit on this road: 65 mph", word: "mph", wait: 1.5),
        Sample(name: "date", line: "Launch party: December 24, 2026 at 7:30 PM", word: "December", wait: 1.5),
    ]

    private let coordinator: InvocationCoordinator
    private let dir: URL
    private var log: [String] = []

    init(coordinator: InvocationCoordinator, dir: URL) {
        self.coordinator = coordinator
        self.dir = dir
    }

    /// Папка из аргументов запуска, если запрошена съёмка.
    static func requestedDirectory() -> (URL, String)? {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--demo-screenshots"), i + 1 < args.count else { return nil }
        var lang = "en"
        if let j = args.firstIndex(of: "--demo-language"), j + 1 < args.count { lang = args[j + 1] }
        return (URL(fileURLWithPath: (args[i + 1] as NSString).expandingTildeInPath, isDirectory: true), lang)
    }

    private func note(_ s: String) {
        log.append(s)
        try? log.joined(separator: "\n").write(to: dir.appendingPathComponent("demo-log.txt"), atomically: true, encoding: .utf8)
    }

    private func sleep(_ seconds: Double) async {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    func run(language: String) async {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        note("start \(Date())")
        guard CGPreflightScreenCaptureAccess() else {
            CGRequestScreenCaptureAccess()
            note("NEED_PERMISSION: включите Force Click Manager в «Конфиденциальность и безопасность → Запись экрана»")
            return
        }
        guard AXIsProcessTrusted() else { note("NEED_AX"); return }

        // Только на время съёмки и только в памяти.
        Loc.override = language
        AppSettings.answerLanguageOverride = AnswerLanguage.name(forUI: language)
        CurrencyRates.homeOverride = language == "ru" ? "RUB" : "USD"
        Loc.regionOverride = language == "ru" ? "RU" : "US"

        guard let textArea = await openSamples() else { note("ERROR: TextEdit не открылся"); finish(); return }
        // Пробный снимок: macOS может спросить разрешение на съёмку — даём время нажать «Allow».
        capture(CGRect(x: 0, y: 0, width: 10, height: 10), to: dir.appendingPathComponent("warmup.png"))
        try? FileManager.default.removeItem(at: dir.appendingPathComponent("warmup.png"))
        note("warmup: если появилось окно про запись экрана — нажмите Allow")
        await sleep(12)
        // Снимаем только внутри видимой области документа — без чужих окон вокруг.
        let clip = visibleFrame(of: textArea)

        for s in samples {
            guard let point = center(of: s.word, inLine: s.line, in: textArea) else { note("\(s.name): слово не найдено"); continue }
            coordinator.invoke(source: .hotkey, at: point)
            await sleep(s.wait)
            guard let card = coordinator.cardFrame else { note("\(s.name): карточки нет"); continue }
            var rect = card
            for h in coordinator.highlightFrames { rect = rect.union(h) }
            rect = rect.insetBy(dx: -60, dy: -40)
            if let clip { rect = rect.intersection(clip) }
            capture(rect, to: dir.appendingPathComponent("\(s.name).png"))
            note("\(s.name): ok \(card)")
            coordinator.dismissCard()
            await sleep(0.6)
        }
        closeSamples()
        finish()
    }

    private func finish() {
        Loc.override = nil
        AppSettings.answerLanguageOverride = nil
        CurrencyRates.homeOverride = nil
        Loc.regionOverride = nil
        note("DONE")
        NSApp.terminate(nil)
    }

    // MARK: - TextEdit

    private var textEdit: NSRunningApplication?
    private var docURL: URL?

    private func openSamples() async -> AXUIElement? {
        let text = NSMutableAttributedString()
        let style = NSMutableParagraphStyle()
        style.paragraphSpacing = 22
        for s in samples {
            text.append(NSAttributedString(string: s.line + "\n", attributes: [
                .font: NSFont.systemFont(ofSize: 24),
                .paragraphStyle: style,
            ]))
        }
        let url = dir.appendingPathComponent("Force Click Manager demo.rtf")
        guard let data = try? text.data(from: NSRange(location: 0, length: text.length),
                                        documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]) else { return nil }
        try? data.write(to: url)
        docURL = url
        guard let te = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.TextEdit") else { return nil }
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = true
        textEdit = try? await NSWorkspace.shared.open([url], withApplicationAt: te, configuration: cfg)
        guard let pid = textEdit?.processIdentifier else { return nil }
        let app = AXUIElementCreateApplication(pid)
        for _ in 0..<30 {
            await sleep(0.3)
            if let win = windows(app).first(where: { (attr($0, kAXTitleAttribute) as? String)?.contains("demo") == true }) {
                // Окно в удобное место и размер.
                var pos = CGPoint(x: 60, y: 40)
                var size = CGSize(width: 1180, height: 860)
                if let p = AXValueCreate(.cgPoint, &pos) { AXUIElementSetAttributeValue(win, kAXPositionAttribute as CFString, p) }
                if let v = AXValueCreate(.cgSize, &size) { AXUIElementSetAttributeValue(win, kAXSizeAttribute as CFString, v) }
                await sleep(0.5)
                if let area = find(role: "AXTextArea", in: win, depth: 0) { return area }
            }
        }
        return nil
    }

    private func closeSamples() {
        guard let pid = textEdit?.processIdentifier else { return }
        let app = AXUIElementCreateApplication(pid)
        for win in windows(app) where (attr(win, kAXTitleAttribute) as? String)?.contains("demo") == true {
            if let close = attr(win, kAXCloseButtonAttribute) {
                AXUIElementPerformAction(close as! AXUIElement, kAXPressAction as CFString)
            }
        }
        if let u = docURL { try? FileManager.default.removeItem(at: u) }
    }

    private func attr(_ el: AXUIElement, _ name: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(el, name as CFString, &v) == .success ? v : nil
    }

    private func windows(_ app: AXUIElement) -> [AXUIElement] {
        (attr(app, kAXWindowsAttribute) as? [AXUIElement]) ?? []
    }

    private func find(role: String, in el: AXUIElement, depth: Int) -> AXUIElement? {
        if (attr(el, kAXRoleAttribute) as? String) == role { return el }
        guard depth < 8, let kids = attr(el, kAXChildrenAttribute) as? [AXUIElement] else { return nil }
        for k in kids { if let f = find(role: role, in: k, depth: depth + 1) { return f } }
        return nil
    }

    /// Видимая часть документа (область прокрутки вокруг текста) в координатах AppKit.
    private func visibleFrame(of area: AXUIElement) -> CGRect? {
        guard let parent = attr(area, kAXParentAttribute) else { return nil }
        let el = parent as! AXUIElement
        guard let p = attr(el, kAXPositionAttribute), let z = attr(el, kAXSizeAttribute) else { return nil }
        var pos = CGPoint.zero, size = CGSize.zero
        AXValueGetValue(p as! AXValue, .cgPoint, &pos)
        AXValueGetValue(z as! AXValue, .cgSize, &size)
        let h = NSScreen.screens.first?.frame.height ?? 0
        return CGRect(x: pos.x, y: h - pos.y - size.height, width: size.width, height: size.height)
    }

    /// Центр слова на экране в координатах AppKit.
    private func center(of word: String, inLine line: String, in area: AXUIElement) -> CGPoint? {
        guard let value = attr(area, kAXValueAttribute) as? String else { return nil }
        let ns = value as NSString
        let lineRange = ns.range(of: line)
        guard lineRange.location != NSNotFound else { return nil }
        let r = ns.range(of: word, options: [], range: lineRange)
        guard r.location != NSNotFound else { return nil }
        var cf = CFRange(location: r.location, length: r.length)
        guard let rv = AXValueCreate(.cfRange, &cf) else { return nil }
        var out: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(area, kAXBoundsForRangeParameterizedAttribute as CFString, rv, &out) == .success,
              let b = out else { return nil }
        var rect = CGRect.zero
        guard AXValueGetValue(b as! AXValue, .cgRect, &rect) else { return nil }
        let h = NSScreen.screens.first?.frame.height ?? 0
        return CGPoint(x: rect.midX, y: h - rect.midY)
    }

    // MARK: - Снимок

    /// rect — в координатах AppKit; screencapture ждёт точки от левого верхнего угла главного экрана.
    private func capture(_ rect: CGRect, to url: URL) {
        let h = NSScreen.screens.first?.frame.height ?? 0
        let r = rect.integral
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        p.arguments = ["-x", "-R", "\(Int(r.minX)),\(Int(h - r.maxY)),\(Int(r.width)),\(Int(r.height))", url.path]
        try? p.run()
        p.waitUntilExit()
    }
}
