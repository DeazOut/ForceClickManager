import AppKit
import SwiftUI
import Combine

enum CardAction {
    case task(AnswerTask)
    case copy, google, retry, useSelection, openAccessibility, openSettings, close
}

final class CardModel: ObservableObject {
    enum State: Equatable {
        case loading
        case answer(String)
        case error(String, retry: Bool)
        case info(String)
        case confirmSelection
        case permission
        case diagnostic(String)
        case special
    }

    @Published var title = ""
    @Published var subtitle = ""
    @Published var state: State = .loading { didSet { QAReport.write("card.state: \(state)") } }
    @Published var canAct = false
    @Published var copied = false
    /// Умная карточка по типу текста (ссылка, адрес, сумма…). nil — обычный ответ.
    @Published var special: SmartCard?

    var cardWidth: CGFloat { special?.width ?? 360 }

    var onAction: (CardAction) -> Void = { _ in }

    func present(title: String, subtitle: String, state: State, special: SmartCard? = nil) {
        if case .link(let old)? = self.special { Task { @MainActor in old.stop() } }
        self.title = title
        self.subtitle = subtitle
        self.special = special
        self.state = state
        copied = false
        canAct = false
    }
}

@MainActor
struct CardView: View {
    @ObservedObject var model: CardModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(model.title)
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Button { model.onAction(.close) } label: {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .bold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Закрыть (Esc)")
            }
            if !model.subtitle.isEmpty {
                Text(model.subtitle).font(.caption).foregroundStyle(.secondary)
            }
            content
            if model.canAct { actions }
        }
        .padding(14)
        .frame(width: model.cardWidth, alignment: .leading)
    }

    @ViewBuilder private var content: some View {
        switch model.state {
        case .loading:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Ищу ответ…").foregroundStyle(.secondary)
            }
        case .answer(let a):
            Text(a)
                .font(.system(size: 13))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        case .error(let msg, let retry):
            VStack(alignment: .leading, spacing: 8) {
                Label(msg, systemImage: "exclamationmark.triangle")
                    .font(.system(size: 12))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    if retry { Button("Повторить") { model.onAction(.retry) } }
                    Button("Настройки…") { model.onAction(.openSettings) }
                }.controlSize(.small)
            }
        case .info(let msg):
            Text(msg).font(.system(size: 13)).foregroundStyle(.secondary)
        case .confirmSelection:
            VStack(alignment: .leading, spacing: 8) {
                Text("Не удалось определить слово под указателем. Приложение сообщает только выделенный текст — использовать его?")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Использовать выделение") { model.onAction(.useSelection) }
                    .controlSize(.small)
                    .keyboardShortcut(.defaultAction)
            }
        case .permission:
            VStack(alignment: .leading, spacing: 8) {
                Text("Чтобы прочитать слово под указателем, Force Click Manager нужен доступ в «Конфиденциальность и безопасность → Универсальный доступ» (в macOS 27 — «Device Control and Data Access»). Приложение читает только текст в точке вызова и ничего не меняет.")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Открыть системные настройки") { model.onAction(.openAccessibility) }
                    .controlSize(.small)
            }
        case .diagnostic(let text):
            Text(text)
                .font(.system(size: 12, design: .monospaced))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        case .special:
            if let card = model.special { SmartCardView(card: card) }
        }
    }

    private var actions: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Button("Объяснить") { model.onAction(.task(.explain)) }
                Button("Перевести") { model.onAction(.task(.translate)) }
                Button("Дать пример") { model.onAction(.task(.example)) }
            }
            HStack(spacing: 6) {
                Button(model.copied ? "Скопировано ✓" : "Копировать ответ") { model.onAction(.copy) }
                    .disabled(!isAnswer)
                Button("Открыть в Google") { model.onAction(.google) }
            }
        }
        .controlSize(.small)
        .buttonStyle(.bordered)
    }

    private var isAnswer: Bool {
        if case .answer = model.state { return true }
        return false
    }
}

/// Панель, которая не активирует приложение: фокус остаётся в исходной программе.
final class CardPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

final class CardController {
    let model = CardModel()
    var onClose: (() -> Void)?

    private var panel: CardPanel?
    private var hosting: NSHostingView<CardView>?
    private var anchor: CGRect = .zero
    private var monitors: [Any] = []
    private var cancellable: AnyCancellable?

    var isVisible: Bool { panel?.isVisible == true }

    private func ensurePanel() -> CardPanel {
        if let panel { return panel }
        let p = CardPanel(contentRect: NSRect(x: 0, y: 0, width: 360, height: 120),
                          styleMask: [.nonactivatingPanel, .borderless],
                          backing: .buffered, defer: false)
        p.isFloatingPanel = true
        p.level = .statusBar
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        p.hidesOnDeactivate = false
        p.becomesKeyOnlyIfNeeded = true
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.isReleasedWhenClosed = false

        let effect = NSVisualEffectView()
        effect.material = .popover
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 12
        effect.layer?.masksToBounds = true

        let host = NSHostingView(rootView: CardView(model: model))
        host.frame = effect.bounds
        host.autoresizingMask = [.width, .height]
        effect.addSubview(host)
        p.contentView = effect

        panel = p
        hosting = host
        cancellable = model.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { self?.layout() }
        }
        return p
    }

    /// anchor — прямоугольник слова или указателя в координатах AppKit.
    func show(anchor: CGRect) {
        let p = ensurePanel()
        self.anchor = anchor
        layout()
        if !p.isVisible { p.orderFrontRegardless() }
        installMonitors()
    }

    func layout() {
        guard let panel, let hosting else { return }
        let size = hosting.fittingSize
        let center = CGPoint(x: anchor.midX, y: anchor.midY)
        let screen = NSScreen.screens.first { $0.frame.contains(center) } ?? NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let frame = CardPlacement.frame(size: CGSize(width: max(size.width, 200), height: max(size.height, 40)), anchor: anchor, visible: visible)
        panel.setFrame(frame, display: true)
        QAReport.write("card.frame: \(frame) visible: \(visible) anchor: \(anchor)")
    }

    func close() {
        let wasVisible = isVisible
        panel?.orderOut(nil)
        if case .link(let m)? = model.special { Task { @MainActor in m.stop() } }
        removeMonitors()
        if wasVisible { onClose?() }
    }

    private func installMonitors() {
        guard monitors.isEmpty else { return }
        // Escape, пока фокус в исходном приложении
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: { [weak self] e in
            if e.keyCode == 53 { DispatchQueue.main.async { self?.close() } }
        }) { monitors.append(m) }
        // Escape, если пользователь кликнул в карточку
        if let m = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] e in
            guard let self, e.window === self.panel, e.keyCode == 53 else { return e }
            self.close()
            return nil
        }) { monitors.append(m) }
        // Клик снаружи
        if let m = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown], handler: { [weak self] _ in
            DispatchQueue.main.async { self?.close() }
        }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] e in
            if let self, e.window !== self.panel { self.close() }
            return e
        }) { monitors.append(m) }
    }

    private func removeMonitors() {
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors.removeAll()
    }
}
