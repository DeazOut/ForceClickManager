import AppKit
import ScreenCaptureKit
import Vision

/// Запасной способ для приложений, которые не отдают текст через Универсальный доступ («Книги», картинки, сканы):
/// снимок небольшой области вокруг указателя (только окна под указателем) и распознавание текста средствами macOS.
/// Снимок живёт только в памяти, нигде не сохраняется и никуда не отправляется.
@available(macOS 14.0, *)
enum ScreenOCR {
    /// Размер области вокруг указателя, в пунктах.
    static let area = CGSize(width: 760, height: 220)

    static var hasPermission: Bool { CGPreflightScreenCaptureAccess() }

    /// Один раз показывает системный запрос «Запись экрана».
    static func requestPermissionOnce() {
        let key = "ocrPermissionRequested"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        _ = CGRequestScreenCaptureAccess()
    }

    /// point — координаты Accessibility (от левого верхнего угла основного экрана).
    static func extract(atAX point: CGPoint, pid: pid_t, app: AppInfo) async -> ExtractedText? {
        QAReport.write("ocr: старт")
        guard let shot = await capture(around: point, pid: pid) else {
            QAReport.write("ocr: снимок не получен")
            return nil
        }
        let lines = recognize(shot.image)
        QAReport.write("ocr: строк \(lines.count)")
        return OCRLayout(lines: lines, captureRect: shot.rect).word(at: point, app: app)
    }

    // MARK: Снимок

    private struct Shot { let image: CGImage; let rect: CGRect }

    /// Снимок через ScreenCaptureKit (до 2 с), иначе — системной утилитой screencapture.
    private static func capture(around point: CGPoint, pid: pid_t) async -> Shot? {
        let sck: Shot? = await withTaskGroup(of: Shot?.self) { group in
            group.addTask { await captureSCK(around: point, pid: pid) }
            group.addTask { try? await Task.sleep(nanoseconds: 2_000_000_000); return nil }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
        if let sck { QAReport.write("ocr: снимок ScreenCaptureKit"); return sck }
        QAReport.write("ocr: ScreenCaptureKit не ответил — пробую screencapture")
        return await captureCLI(around: point)
    }

    /// Область вокруг точки, обрезанная по экрану, на котором точка.
    private static func region(around point: CGPoint) -> CGRect {
        let r = CGRect(x: point.x - area.width / 2, y: point.y - area.height / 2, width: area.width, height: area.height)
        let h = NSScreen.screens.first?.frame.height ?? 0
        let screens = NSScreen.screens.map { CGRect(x: $0.frame.minX, y: h - $0.frame.maxY, width: $0.frame.width, height: $0.frame.height) }
        guard let screen = screens.first(where: { $0.contains(point) }) else { return r }
        return r.intersection(screen)
    }

    private static func captureCLI(around point: CGPoint) async -> Shot? {
        let rect = region(around: point).integral
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("fcm-ocr-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: url) }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        p.arguments = ["-x", "-t", "png", "-R", "\(Int(rect.minX)),\(Int(rect.minY)),\(Int(rect.width)),\(Int(rect.height))", url.path]
        do { try p.run() } catch { QAReport.write("ocr: screencapture не запустился"); return nil }
        let deadline = Date().addingTimeInterval(4)
        while p.isRunning, Date() < deadline { try? await Task.sleep(nanoseconds: 50_000_000) }
        if p.isRunning { p.terminate(); QAReport.write("ocr: screencapture не успел"); return nil }
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            QAReport.write("ocr: screencapture без снимка (код \(p.terminationStatus))")
            return nil
        }
        QAReport.write("ocr: снимок screencapture")
        return Shot(image: image, rect: rect)
    }

    private static func captureSCK(around point: CGPoint, pid: pid_t) async -> Shot? {
        guard let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true) else { return nil }
        // Самое верхнее окно приложения под указателем (список идёт сверху вниз).
        guard let window = content.windows.first(where: {
            $0.owningApplication?.processID == pid && $0.windowLayer == 0 && $0.frame.contains(point)
        }) else { return nil }
        let rect = region(around: point).intersection(window.frame)
        guard rect.width > 20, rect.height > 10 else { return nil }

        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let cocoaPoint = CGPoint(x: point.x, y: primaryHeight - point.y)
        let scale = NSScreen.screens.first(where: { $0.frame.contains(cocoaPoint) })?.backingScaleFactor ?? 2

        let filter = SCContentFilter(desktopIndependentWindow: window)
        let config = SCStreamConfiguration()
        config.sourceRect = rect.offsetBy(dx: -window.frame.minX, dy: -window.frame.minY)
        config.width = Int(rect.width * scale)
        config.height = Int(rect.height * scale)
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true
        guard let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) else { return nil }
        return Shot(image: image, rect: rect)
    }

    // MARK: Распознавание

    private static func recognize(_ image: CGImage) -> [OCRLayout.Line] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        let supported = (try? request.supportedRecognitionLanguages()) ?? []
        let wanted = ["ru-RU", "en-US", "uk-UA", "de-DE", "fr-FR", "es-ES", "it-IT", "pt-BR"]
        request.recognitionLanguages = wanted.filter { supported.contains($0) }
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        try? handler.perform([request])
        return (request.results ?? []).compactMap { obs in
            guard let c = obs.topCandidates(1).first else { return nil }
            return OCRLayout.Line(text: c.string, box: obs.boundingBox) { range in
                (try? c.boundingBox(for: range))?.boundingBox
            }
        }
    }
}

/// Раскладка распознанных строк: слово под указателем, контекст (абзац в колонке) и рамки фрагментов.
/// Рамки Vision — нормализованные, начало слева снизу; переводим в координаты Accessibility.
struct OCRLayout {
    struct Line {
        let text: String
        let box: CGRect
        /// Рамка подстроки (нормализованная) — от распознавателя.
        let boxFor: (Range<String.Index>) -> CGRect?
    }

    let lines: [Line]
    let captureRect: CGRect

    func axRect(_ box: CGRect) -> CGRect {
        CGRect(x: captureRect.minX + box.minX * captureRect.width,
               y: captureRect.minY + (1 - box.maxY) * captureRect.height,
               width: box.width * captureRect.width,
               height: box.height * captureRect.height)
    }

    func word(at point: CGPoint, app: AppInfo) -> ExtractedText? {
        // Строка под указателем.
        guard let hitIndex = lines.indices.first(where: { axRect(lines[$0].box).insetBy(dx: -3, dy: -3).contains(point) }) else { return nil }
        let hit = lines[hitIndex]

        // Слово под указателем в этой строке.
        var best: (range: Range<String.Index>, rect: CGRect)?
        hit.text.enumerateSubstrings(in: hit.text.startIndex..<hit.text.endIndex, options: .byWords) { _, r, _, stop in
            guard let b = hit.boxFor(r) else { return }
            let rect = axRect(b)
            if rect.insetBy(dx: -3, dy: -4).contains(point) { best = (r, rect); stop = true }
        }
        guard let word = best else { return nil }

        // Контекст: строки той же колонки сверху вниз, соседние по вертикали к строке под указателем.
        let hitRect = axRect(hit.box)
        let column = lines.enumerated()
            .filter { _, l in
                let r = axRect(l.box)
                let overlap = min(r.maxX, hitRect.maxX) - max(r.minX, hitRect.minX)
                return overlap > min(r.width, hitRect.width) * 0.5
            }
            .sorted { axRect($0.element.box).minY < axRect($1.element.box).minY }

        var context = ""
        var segments: [(line: Line, start: Int)] = []
        var wordRange: NSRange?
        for (i, l) in column {
            if !context.isEmpty {
                // Перенос со знаком «-» в конце строки склеиваем без пробела.
                if context.hasSuffix("-") && !context.hasSuffix(" -") { context.removeLast() } else { context += " " }
            }
            let start = (context as NSString).length
            segments.append((l, start))
            if i == hitIndex {
                let ns = NSRange(word.range, in: l.text)
                wordRange = NSRange(location: start + ns.location, length: ns.length)
            }
            context += l.text
        }
        guard let wr = wordRange else { return nil }
        let wordText = (context as NSString).substring(with: wr)

        let segs = segments
        let lineRects: (NSRange) -> [CGRect] = { range in
            var out: [CGRect] = []
            for s in segs {
                let len = (s.line.text as NSString).length
                let lineRange = NSRange(location: s.start, length: len)
                let part = NSIntersectionRange(range, lineRange)
                guard part.length > 0,
                      let r = Range(NSRange(location: part.location - s.start, length: part.length), in: s.line.text),
                      let b = s.line.boxFor(r) else { continue }
                out.append(axRect(b))
            }
            return out
        }

        var t = ExtractedText(
            text: wordText, kind: .word, anchorAX: word.rect,
            sentence: SentenceFinder.sentence(in: context, containing: wr),
            app: app, method: L("распознавание текста с экрана"),
            context: context, rangeInContext: wr)
        t.contextBounds = { range in
            let rects = lineRects(range)
            return rects.isEmpty ? nil : rects.dropFirst().reduce(rects[0]) { $0.union($1) }
        }
        t.contextLineRects = lineRects
        return t
    }
}
