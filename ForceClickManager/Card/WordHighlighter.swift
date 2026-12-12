import AppKit

/// Жёлтая подсветка слова под указателем — как у системного словаря при сильном нажатии.
/// Окно прозрачно для мыши и не забирает фокус у исходного приложения.
final class WordHighlighter {
    private var panel: NSPanel?
    private var hideWork: DispatchWorkItem?

    private func ensurePanel() -> NSPanel {
        if let panel { return panel }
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
        panel = p
        return p
    }

    /// rect — границы слова в координатах AppKit.
    func show(_ rect: CGRect, autoHideAfter seconds: Double? = nil) {
        hideWork?.cancel()
        guard rect.width > 1, rect.height > 1, rect.height < 120, rect.width < 900 else { hide(); return }
        let p = ensurePanel()
        p.setFrame(rect.insetBy(dx: -3, dy: -1).integral, display: true)
        p.alphaValue = 0
        p.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.12
            p.animator().alphaValue = 1
        }
        QAReport.write("highlight.frame: \(p.frame)")
        if let seconds {
            let work = DispatchWorkItem { [weak self] in self?.hide() }
            hideWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
        }
    }

    /// Перенести подсветку без анимации — текст прокрутили.
    func move(_ rect: CGRect) {
        guard let panel, panel.isVisible, rect.width > 1, rect.height > 1 else { return }
        panel.setFrame(rect.insetBy(dx: -3, dy: -1).integral, display: true)
    }

    var isVisible: Bool { panel?.isVisible == true }

    func hide() {
        hideWork?.cancel()
        hideWork = nil
        panel?.orderOut(nil)
    }
}
