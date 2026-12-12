import AppKit

/// Жёлтая подсветка слова под указателем — как у системного словаря при сильном нажатии.
/// Фрагмент, перенесённый на следующую строку, подсвечивается по строкам — отдельной рамкой на каждой.
/// Окна прозрачны для мыши и не забирают фокус у исходного приложения.
final class WordHighlighter {
    private var panels: [NSPanel] = []
    private var shown: [CGRect] = []
    private var hideWork: DispatchWorkItem?

    private func makePanel() -> NSPanel {
        let p = NSPanel(contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        p.isFloatingPanel = true
        p.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue - 1)
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        p.ignoresMouseEvents = true
        p.hidesOnDeactivate = false
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.isReleasedWhenClosed = false

        let v = NSView()
        v.wantsLayer = true
        v.layer?.backgroundColor = NSColor(calibratedRed: 1.0, green: 0.84, blue: 0.04, alpha: 0.42).cgColor
        v.layer?.borderColor = NSColor(calibratedRed: 1.0, green: 0.78, blue: 0.0, alpha: 0.9).cgColor
        v.layer?.borderWidth = 1.5
        v.layer?.cornerRadius = 4
        p.contentView = v
        return p
    }

    private func valid(_ r: CGRect) -> Bool {
        r.width > 1 && r.height > 1 && r.height < 120 && r.width < 1400
    }

    /// rect — границы слова в координатах AppKit.
    func show(_ rect: CGRect, autoHideAfter seconds: Double? = nil) {
        show([rect], autoHideAfter: seconds)
    }

    /// rects — по одному прямоугольнику на строку, в координатах AppKit.
    func show(_ rects: [CGRect], autoHideAfter seconds: Double? = nil) {
        hideWork?.cancel()
        let good = Array(rects.filter(valid).prefix(6))
        guard !good.isEmpty else { hide(); return }
        while panels.count < good.count { panels.append(makePanel()) }
        for (i, p) in panels.enumerated() {
            guard i < good.count else { p.orderOut(nil); continue }
            p.setFrame(good[i].insetBy(dx: -3, dy: -1).integral, display: true)
            p.alphaValue = 0
            p.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.12
                p.animator().alphaValue = 1
            }
        }
        shown = good
        QAReport.write("highlight.frame: \(good.map { "\($0)" }.joined(separator: " | "))")
        if let seconds {
            let work = DispatchWorkItem { [weak self] in self?.hide() }
            hideWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
        }
    }

    /// Сдвинуть подсветку без анимации — текст прокрутили.
    func move(by dx: CGFloat, _ dy: CGFloat, from original: [CGRect]) {
        guard isVisible else { return }
        for (i, r) in original.enumerated() where i < panels.count && panels[i].isVisible {
            panels[i].setFrame(r.offsetBy(dx: dx, dy: dy).insetBy(dx: -3, dy: -1).integral, display: true)
        }
    }

    var isVisible: Bool { panels.contains { $0.isVisible } }
    var current: [CGRect] { shown }

    func hide() {
        hideWork?.cancel()
        hideWork = nil
        panels.forEach { $0.orderOut(nil) }
        shown = []
    }
}
