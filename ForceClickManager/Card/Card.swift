import AppKit
import SwiftUI
import Combine

enum CardAction {
    case task(AnswerTask)
    case copy, google, retry, useSelection, openAccessibility, openSettings, close
    case signIn(CloudLoginProvider)
    case openPro
    /// Сохранить слово в закладки: nil — папка «Сохранённое».
    case save(folderId: String?)
    case saveToNewFolder
}

/// Что предложить, когда лимит Force Click Cloud кончился.
enum Upsell: Equatable {
    case signIn   // гостю — войти
    case pro      // с аккаунтом — Pro
    case none     // предел Pro — просто сообщение
}

final class CardModel: ObservableObject {
    enum State: Equatable {
        case loading
        case answer(String)
        case error(String, retry: Bool)
        case upsell(String, Upsell)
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
    /// Если содержимое выше экрана — карточка прокручивается внутри себя на этой высоте.
    @Published var scrollHeight: CGFloat?

    enum SaveState: Equatable { case idle, saving, saved(String), failed(String) }
    /// Закладка для текущего слова.
    @Published var saveState: SaveState = .idle
    /// Гостю: «войдите, чтобы сохранять».
    @Published var saveHint: String?

    var cardWidth: CGFloat { special?.width ?? 360 }

    var onAction: (CardAction) -> Void = { _ in }

    func present(title: String, subtitle: String, state: State, special: SmartCard? = nil) {
        if case .link(let old)? = self.special { Task { @MainActor in old.stop() } }
        self.title = title
        self.subtitle = subtitle
        self.saveState = .idle
        self.saveHint = nil
        self.special = special
        self.scrollHeight = nil
        self.state = state
        copied = false
        canAct = false
    }
}

@MainActor
struct CardView: View {
    @ObservedObject var model: CardModel

    var body: some View {
        if let h = model.scrollHeight {
            ScrollView(.vertical) { card }
                .frame(width: model.cardWidth, height: h)
        } else {
            card
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Без кнопки закрытия: карточка исчезает от щелчка мимо, Esc, ⌘Tab или смены рабочего стола.
            Text(model.title)
                .font(.system(size: 15, weight: .semibold))
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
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
                Text(L("Ищу ответ…")).foregroundStyle(.secondary)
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
                    if retry { Button(L("Повторить")) { model.onAction(.retry) } }
                    Button(L("Настройки…")) { model.onAction(.openSettings) }
                }.controlSize(.small)
            }
        case .upsell(let msg, let kind):
            VStack(alignment: .leading, spacing: 8) {
                Label(msg, systemImage: kind == .signIn ? "person.crop.circle.badge.plus" : "star.circle")
                    .font(.system(size: 12))
                    .fixedSize(horizontal: false, vertical: true)
                UpsellButtons(kind: kind) { model.onAction($0) }
            }
        case .info(let msg):
            Text(msg).font(.system(size: 13)).foregroundStyle(.secondary)
        case .confirmSelection:
            VStack(alignment: .leading, spacing: 8) {
                Text(L("Не удалось определить слово под указателем. Приложение сообщает только выделенный текст — использовать его?"))
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button(L("Использовать выделение")) { model.onAction(.useSelection) }
                    .controlSize(.small)
                    .keyboardShortcut(.defaultAction)
            }
        case .permission:
            VStack(alignment: .leading, spacing: 8) {
                Text(L("Чтобы прочитать слово под указателем, Force Click Manager нужен доступ в «Конфиденциальность и безопасность → Универсальный доступ» (в macOS 27 — «Device Control and Data Access»). Приложение читает только текст в точке вызова и ничего не меняет."))
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button(L("Открыть системные настройки")) { model.onAction(.openAccessibility) }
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
                Button(L("Объяснить")) { model.onAction(.task(.explain)) }
                Button(L("Перевести")) { model.onAction(.task(.translate)) }
                Button(L("Дать пример")) { model.onAction(.task(.example)) }
            }
            HStack(spacing: 6) {
                Button(model.copied ? L("Скопировано ✓") : L("Копировать ответ")) { model.onAction(.copy) }
                    .disabled(!isAnswer)
                Button(L("Открыть в Google")) { model.onAction(.google) }
            }
            SaveWordButton(model: model, enabled: isAnswer)
            if let hint = model.saveHint {
                Text(hint).font(.system(size: 11)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                UpsellButtons(kind: .signIn) { model.onAction($0) }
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

/// «★ Сохранить» — в «Сохранённое» одним нажатием; стрелка — выбрать папку или создать новую.
struct SaveWordButton: View {
    @ObservedObject var model: CardModel
    @ObservedObject var store = SavedStore.shared
    let enabled: Bool

    var body: some View {
        HStack(spacing: 6) {
            Menu {
                Button(SavedStore.defaultFolderName) { model.onAction(.save(folderId: nil)) }
                ForEach(store.folders) { f in
                    Button(f.name) { model.onAction(.save(folderId: f.id)) }
                }
                Divider()
                Button(L("Новая папка…")) { model.onAction(.saveToNewFolder) }
            } label: {
                Label(title, systemImage: isSaved ? "star.fill" : "star")
            } primaryAction: {
                model.onAction(.save(folderId: nil))
            }
            .fixedSize()
            .disabled(!enabled || model.saveState == .saving)
            if case .failed(let msg) = model.saveState {
                Text(msg).font(.system(size: 11)).foregroundStyle(.orange).lineLimit(2)
            }
        }
    }

    private var isSaved: Bool { if case .saved = model.saveState { return true }; return false }

    private var title: String {
        switch model.saveState {
        case .saving: return L("Сохраняю…")
        case .saved(let folder): return LF("Сохранено в «%@»", folder)
        default: return L("Сохранить")
        }
    }
}

/// Кнопки «Войти через …» или «Подробнее о Pro» — в карточке ответа и в умных карточках.
struct UpsellButtons: View {
    let kind: Upsell
    let action: (CardAction) -> Void

    var body: some View {
        HStack(spacing: 6) {
            switch kind {
            case .signIn:
                ForEach(CloudLoginProvider.allCases) { p in
                    Button(p.buttonTitle) { action(.signIn(p)) }
                }
            case .pro:
                Button(L("Подробнее о Pro")) { action(.openPro) }
            case .none:
                EmptyView()
            }
        }
        .controlSize(.small)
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
    private var innerCancellable: AnyCancellable?

    var isVisible: Bool { panel?.isVisible == true }
    var frame: CGRect? { isVisible ? panel?.frame : nil }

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
            DispatchQueue.main.async {
                self?.subscribeInner()
                self?.layout()
            }
        }
        return p
    }

    /// anchor — прямоугольник слова или указателя в координатах AppKit.
    func show(anchor: CGRect) {
        let p = ensurePanel()
        self.anchor = anchor
        fadeGeneration += 1 // отменяет незавершённое исчезновение
        p.ignoresMouseEvents = false
        layout()
        if !p.isVisible || p.alphaValue < 1 {
            if !p.isVisible { p.alphaValue = 0 }
            p.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.1
                p.animator().alphaValue = 1
            }
        }
        installMonitors()
    }

    /// Счётчик для плавного исчезновения: новое появление отменяет старое исчезновение.
    private var fadeGeneration = 0

    /// Курс валют, организации рядом с адресом, пересказ страницы приходят позже —
    /// следим и за моделью умной карточки, чтобы окно выросло и кнопки внизу не обрезались.
    private var innerID: ObjectIdentifier?
    private func subscribeInner() {
        let obj: AnyObject?
        let pub: ObservableObjectPublisher?
        switch model.special {
        case .info(let m)?: obj = m; pub = m.objectWillChange
        case .map(let m)?: obj = m; pub = m.objectWillChange
        case .link(let m)?: obj = m; pub = m.objectWillChange
        case nil: obj = nil; pub = nil
        }
        let id = obj.map(ObjectIdentifier.init)
        guard id != innerID else { return }
        innerID = id
        innerCancellable = pub?.sink { [weak self] _ in
            // objectWillChange приходит до изменения — пересчитываем размер на следующем витке.
            DispatchQueue.main.async { self?.layout() }
        }
    }

    func layout(log: Bool = true) {
        guard let panel, let hosting else { return }
        let size = hosting.fittingSize
        let center = CGPoint(x: anchor.midX, y: anchor.midY)
        let screen = NSScreen.screens.first { $0.frame.contains(center) } ?? NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let maxHeight = min(visible.height - 2 * CardPlacement.margin, 760)
        if model.scrollHeight == nil, size.height > maxHeight {
            model.scrollHeight = maxHeight // перерисовка вызовет layout ещё раз
            return
        }
        let frame = CardPlacement.frame(size: CGSize(width: max(size.width, 200), height: max(size.height, 40)), anchor: anchor, visible: visible)
        panel.setFrame(frame, display: true)
        if log { QAReport.write("card.frame: \(frame) visible: \(visible) anchor: \(anchor)") }
    }

    /// Закрыть карточку быстрым плавным исчезновением (0,15 с). Мышь сразу проходит сквозь неё.
    func close() {
        let wasVisible = isVisible && (panel?.alphaValue ?? 0) > 0
        if case .link(let m)? = model.special { Task { @MainActor in m.stop() } }
        removeMonitors()
        if let p = panel, p.isVisible {
            fadeGeneration += 1
            let gen = fadeGeneration
            p.ignoresMouseEvents = true
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.15
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                p.animator().alphaValue = 0
            }, completionHandler: { [weak self] in
                guard let self, self.fadeGeneration == gen else { return }
                p.orderOut(nil)
                p.ignoresMouseEvents = false
                p.alphaValue = 1
            })
        }
        if wasVisible { onClose?() }
    }

    private var shownAt = Date.distantPast
    private var observers: [NSObjectProtocol] = []

    /// Карточка живёт, пока она актуальна: любое действие «мимо» её убирает.
    private func installMonitors() {
        shownAt = Date()
        guard monitors.isEmpty else { return }
        let closeSoon: (String) -> Void = { [weak self] why in
            DispatchQueue.main.async {
                guard let self, self.isVisible else { return }
                QAReport.write("card.dismiss: \(why)")
                self.close()
            }
        }
        // Клавиши в другом приложении: Esc закрывает; сочетания с ⌘ (⌘W, ⌘T, ⌘Q…) — тоже, ведь контекст уже другой.
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: { e in
            if e.keyCode == 53 { closeSoon("esc") }
            else if e.modifierFlags.contains(.command) { closeSoon("cmd-key") }
        }) { monitors.append(m) }
        // Escape, если пользователь щёлкнул в карточку
        if let m = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] e in
            guard let self, e.window === self.panel, e.keyCode == 53 else { return e }
            self.close()
            return nil
        }) { monitors.append(m) }
        // Щелчок или касание трекпада в любом месте вне карточки
        if let m = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown], handler: { _ in
            closeSoon("click-outside")
        }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] e in
            if let self, e.window !== self.panel { self.close() }
            return e
        }) { monitors.append(m) }
        // Прокрутка или свайп в другом приложении: текст уехал — карточка и подсветка плавно исчезают.
        // Первые 0,4 с игнорируем: это может быть инерция прокрутки, начатой до нажатия.
        if let m = NSEvent.addGlobalMonitorForEvents(matching: [.scrollWheel, .swipe], handler: { [weak self] e in
            guard let self, Date().timeIntervalSince(self.shownAt) > 0.4 else { return }
            if e.type == .scrollWheel, abs(e.scrollingDeltaY) + abs(e.scrollingDeltaX) < 1 { return }
            closeSoon("scroll")
        }) { monitors.append(m) }

        // ⌘Tab, щелчок в Dock, переход в другое приложение, смена рабочего стола, сон экрана.
        let ws = NSWorkspace.shared.notificationCenter
        let names: [(Notification.Name, String)] = [
            (NSWorkspace.didActivateApplicationNotification, "app-switch"),
            (NSWorkspace.activeSpaceDidChangeNotification, "space-change"),
            (NSWorkspace.screensDidSleepNotification, "screen-sleep"),
            (NSWorkspace.sessionDidResignActiveNotification, "session-switch"),
        ]
        for (name, why) in names {
            observers.append(ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                guard let self, Date().timeIntervalSince(self.shownAt) > 0.25 else { return }
                closeSoon(why)
            })
        }
    }

    private func removeMonitors() {
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors.removeAll()
        observers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        observers.removeAll()
    }
}

/// Короткая подсказка внизу экрана («Текст не найден…»). Не перехватывает мышь, исчезает сама.
final class ToastController {
    private var panel: NSPanel?
    private var label: NSTextField?
    private var hideWork: DispatchWorkItem?

    private func ensurePanel() -> NSPanel {
        if let panel { return panel }
        let p = NSPanel(contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        p.isFloatingPanel = true
        p.level = .statusBar
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        p.ignoresMouseEvents = true
        p.hidesOnDeactivate = false
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.isReleasedWhenClosed = false

        let effect = NSVisualEffectView()
        effect.material = .hudWindow
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 10
        effect.layer?.masksToBounds = true

        let l = NSTextField(labelWithString: "")
        l.font = .systemFont(ofSize: 13, weight: .medium)
        l.textColor = .labelColor
        l.alignment = .center
        l.translatesAutoresizingMaskIntoConstraints = false
        effect.addSubview(l)
        NSLayoutConstraint.activate([
            l.centerXAnchor.constraint(equalTo: effect.centerXAnchor),
            l.centerYAnchor.constraint(equalTo: effect.centerYAnchor),
        ])
        p.contentView = effect
        panel = p
        label = l
        return p
    }

    /// near — точка вызова в координатах AppKit: подсказка появится внизу того же экрана.
    func show(_ text: String, near point: CGPoint, seconds: Double = 1.8) {
        hideWork?.cancel()
        let p = ensurePanel()
        label?.stringValue = text
        let textSize = label?.intrinsicContentSize ?? CGSize(width: 300, height: 16)
        let size = CGSize(width: ceil(textSize.width) + 32, height: 34)
        let screen = NSScreen.screens.first { $0.frame.contains(point) } ?? NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        p.setFrame(CGRect(x: visible.midX - size.width / 2, y: visible.minY + 48, width: size.width, height: size.height).integral, display: true)
        p.alphaValue = 0
        p.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.15; p.animator().alphaValue = 1 }
        QAReport.write("toast: \(text)")
        let work = DispatchWorkItem { [weak self] in
            guard let p = self?.panel else { return }
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.25; p.animator().alphaValue = 0 },
                                                completionHandler: { p.orderOut(nil) })
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    func hide() {
        hideWork?.cancel()
        hideWork = nil
        panel?.orderOut(nil)
    }
}
