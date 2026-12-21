import AppKit
import SwiftUI
import Combine

@main
enum ForceClickManagerMain {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory) // только строка меню, без значка в Dock
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class WindowManager: NSObject, NSWindowDelegate {
    static let shared = WindowManager()

    private var settingsWindow: NSWindow?
    private var testWindow: NSWindow?
    private var onboardingWindow: NSWindow?
    private var savedWindow: NSWindow?

    func showSettings() {
        settingsWindow = show(settingsWindow, title: L("Настройки Force Click Manager")) { AnyView(SettingsView()) }
    }

    func showSaved() {
        savedWindow = show(savedWindow, title: L("Сохранённое"), resizable: true) { AnyView(SavedView()) }
    }

    func showTest() {
        DiagnosticsLog.shared.isTesting = true
        testWindow = show(testWindow, title: L("Проверить жест")) { AnyView(TestPanel()) }
    }

    func showOnboarding() {
        onboardingWindow = show(onboardingWindow, title: L("Добро пожаловать в Force Click Manager")) {
            AnyView(OnboardingView(onFinish: { [weak self] in self?.onboardingWindow?.close() }))
        }
    }

    /// Язык интерфейса сменился: пересобираем содержимое открытых окон и их заголовки.
    func relocalize() {
        if let w = settingsWindow {
            w.title = L("Настройки Force Click Manager")
            w.contentViewController = NSHostingController(rootView: SettingsView())
        }
        if let w = testWindow {
            w.title = L("Проверить жест")
            w.contentViewController = NSHostingController(rootView: TestPanel())
        }
        if let w = savedWindow {
            w.title = L("Сохранённое")
            w.contentViewController = NSHostingController(rootView: SavedView())
        }
        if let w = onboardingWindow {
            w.title = L("Добро пожаловать в Force Click Manager")
            w.contentViewController = NSHostingController(rootView: OnboardingView(onFinish: { [weak self] in self?.onboardingWindow?.close() }))
        }
    }

    private func show(_ existing: NSWindow?, title: String, resizable: Bool = false, content: () -> AnyView) -> NSWindow {
        // Пока открыто окно, приложение — обычная программа: есть в Dock и в ⌘Tab, работает меню «Правка».
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        if let w = existing {
            w.makeKeyAndOrderFront(nil)
            return w
        }
        let w = NSWindow(contentViewController: NSHostingController(rootView: content()))
        w.title = title
        w.styleMask = resizable ? [.titled, .closable, .miniaturizable, .resizable] : [.titled, .closable, .miniaturizable]
        if resizable { w.setContentSize(NSSize(width: 920, height: 580)) }
        w.isReleasedWhenClosed = false
        w.delegate = self
        w.center()
        w.makeKeyAndOrderFront(nil)
        return w
    }

    func windowWillClose(_ notification: Notification) {
        guard let w = notification.object as? NSWindow else { return }
        if w === testWindow || w === onboardingWindow {
            // Режим проверки живёт только пока открыт экран проверки.
            DiagnosticsLog.shared.isTesting = false
        }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let open = [self.settingsWindow, self.testWindow, self.onboardingWindow].contains { $0?.isVisible == true }
            if !open { NSApp.setActivationPolicy(.accessory) }
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let settings = AppSettings.shared
    private let diag = DiagnosticsLog.shared
    private lazy var coordinator = InvocationCoordinator()
    private let forceMonitor = ForceClickMonitor()
    private let serviceProvider = ServiceProvider()
    private var statusItem: NSStatusItem!
    private var pauseItem: NSMenuItem!
    private var cancellables = Set<AnyCancellable>()
    private var permissionTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupMainMenu()
        setupStatusItem()
        QAReport.write("launch trusted=\(AXIsProcessTrusted()) activation=\(settings.activation.rawValue) mode=\(settings.resultMode.rawValue)")

        coordinator.openSettings = { WindowManager.shared.showSettings() }
        if let (dir, lang) = DemoShots.requestedDirectory() {
            // Съёмка скриншотов для README: см. App/DemoShots.swift.
            let demo = DemoShots(coordinator: coordinator, dir: dir)
            Task { @MainActor in await demo.run(language: lang) }
        } else {
            Updater.shared.start()
        }

        HotkeyManager.shared.handler = { [weak self] in self?.coordinator.invoke(source: .hotkey) }
        // Правый клик по выделенному тексту → «Спросить Force Click Manager».
        serviceProvider.onText = { [weak self] text, app in self?.coordinator.invoke(selection: text, app: app) }
        NSApp.servicesProvider = serviceProvider
        NSUpdateDynamicServices()
        HotkeyManager.shared.register(settings.shortcut)

        forceMonitor.onForceClick = { [weak self] in self?.coordinator.invoke(source: .forceClick) }
        coordinator.onLinkCard = { [weak self] in self?.forceMonitor.cancelNextClick = true }
        forceMonitor.onPressureEvent = { [weak self] stage, targetPID in
            guard let self, self.diag.isTesting, targetPID != getpid() else { return }
            self.diag.pressureEvents += 1
            self.diag.lastStage = stage
        }

        settings.$shortcut.dropFirst().removeDuplicates().sink { s in
            HotkeyManager.shared.register(s)
        }.store(in: &cancellables)

        settings.$suppressLookUp.sink { [weak self] v in
            self?.forceMonitor.suppressSystemLookUp = v
        }.store(in: &cancellables)

        settings.$activation.sink { [weak self] _ in
            DispatchQueue.main.async { self?.updateForceMonitor() }
        }.store(in: &cancellables)

        settings.$paused.sink { [weak self] _ in
            DispatchQueue.main.async { self?.updateStatusItem() }
        }.store(in: &cancellables)

        // Следим за выдачей разрешений, чтобы обновлять статус и запускать распознаватель.
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.checkPermissions() }
        }
        checkPermissions()

        if !settings.onboardingDone {
            WindowManager.shared.showOnboarding()
        }

        // Аккаунт Force Click Cloud: тариф вошедшего пользователя и уведомление после входа.
        NotificationCenter.default.addObserver(forName: .cloudSignedIn, object: nil, queue: .main) { [weak self] note in
            let who = note.object as? String ?? ""
            Task { @MainActor in
                self?.coordinator.toast.show(who.isEmpty ? L("Вы вошли в Force Click Cloud") : LF("Вы вошли: %@", who), near: NSEvent.mouseLocation, seconds: 2.5)
                await SavedStore.shared.load()
            }
        }
        if CloudAccount.shared.signedIn {
            Task {
                await CloudAccount.shared.refresh()
                await SavedStore.shared.load()
            }
        }
        if DemoShots.requestedDirectory() == nil, settings.onboardingDone {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.migrateToCloudIfNeeded() }
        }
    }

    /// Возврат из браузера после входа: forceclickmanager://auth?code=…
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls { CloudAccount.shared.handle(url: url) }
    }

    /// Один раз после обновления: кто пользовался словарём macOS (источник по умолчанию до 1.0.1),
    /// переходит на Force Click Cloud и может сразу вернуть словарь.
    private func migrateToCloudIfNeeded() {
        let key = "cloudMigration1"
        let d = UserDefaults.standard
        guard !d.bool(forKey: key) else { return }
        d.set(true, forKey: key)
        guard settings.provider == .dictionary else { return }
        settings.provider = .cloud
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = L("Ответы теперь даёт Force Click Cloud")
        alert.informativeText = L("Бесплатная нейросеть объясняет и переводит слова и фразы на любом языке — без ключей и настройки. Вернуть словарь macOS можно в «Настройки → Ответ».")
        alert.addButton(withTitle: L("Хорошо"))
        alert.addButton(withTitle: L("Вернуть словарь"))
        if alert.runModal() == .alertSecondButtonReturn {
            settings.provider = .dictionary
        }
    }

    private func checkPermissions() {
        let trusted = AXIsProcessTrusted()
        if diag.accessibilityGranted != trusted {
            diag.accessibilityGranted = trusted
            QAReport.write("accessibility trusted=\(trusted)")
        }
        if settings.activation == .forceClickBuiltIn, trusted, !forceMonitor.isRunning {
            updateForceMonitor()
        }
    }

    private func updateForceMonitor() {
        if settings.activation == .forceClickBuiltIn && AXIsProcessTrusted() {
            forceMonitor.start()
        } else {
            forceMonitor.stop()
        }
        if diag.forceMonitorRunning != forceMonitor.isRunning {
            diag.forceMonitorRunning = forceMonitor.isRunning
            QAReport.write("forceMonitor running=\(forceMonitor.isRunning)")
        }
    }

    // MARK: - Главное меню (нужно для ⌘V, ⌘C, ⌘A в полях ввода)

    private func setupMainMenu() {
        let main = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu(title: "Force Click Manager")
        appMenu.addItem(item(L("Настройки…"), #selector(openSettings), key: ","))
        appMenu.addItem(.separator())
        appMenu.addItem(NSMenuItem(title: L("Скрыть Force Click Manager"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h"))
        appMenu.addItem(.separator())
        appMenu.addItem(item(L("Выйти"), #selector(quit), key: "q"))
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: L("Правка"))
        edit.addItem(NSMenuItem(title: L("Отменить"), action: Selector(("undo:")), keyEquivalent: "z"))
        let redo = NSMenuItem(title: L("Повторить"), action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(redo)
        edit.addItem(.separator())
        edit.addItem(NSMenuItem(title: L("Вырезать"), action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        edit.addItem(NSMenuItem(title: L("Скопировать"), action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        edit.addItem(NSMenuItem(title: L("Вставить"), action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        edit.addItem(NSMenuItem(title: L("Выбрать все"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        editItem.submenu = edit
        main.addItem(editItem)

        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: L("Окно"))
        windowMenu.addItem(NSMenuItem(title: L("Закрыть"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))
        windowMenu.addItem(NSMenuItem(title: L("Свернуть"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m"))
        windowItem.submenu = windowMenu
        main.addItem(windowItem)

        NSApp.mainMenu = main
        NSApp.windowsMenu = windowMenu
    }

    // MARK: - Строка меню

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        buildStatusMenu()
        // Смена языка интерфейса — переводим меню и открытые окна сразу.
        NotificationCenter.default.addObserver(forName: .uiLanguageChanged, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.setupMainMenu()
                self?.buildStatusMenu()
                WindowManager.shared.relocalize()
            }
        }
    }

    @objc private func openSaved() {
        WindowManager.shared.showSaved()
    }

    @objc private func openSupport() {
        CloudAccount.shared.openSupport()
    }

    @objc private func checkForUpdates() {
        Updater.shared.check(userInitiated: true)
    }

    private func buildStatusMenu() {
        let menu = NSMenu()
        let header = NSMenuItem(title: "Force Click Manager", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())
        menu.addItem(item(L("Настройки…"), #selector(openSettings), key: ","))
        menu.addItem(item(L("Сохранённое…"), #selector(openSaved)))
        menu.addItem(item(L("Проверить жест…"), #selector(openTest)))
        menu.addItem(item(L("Первоначальная настройка…"), #selector(openOnboarding)))
        menu.addItem(item(L("Проверить обновления…"), #selector(checkForUpdates)))
        menu.addItem(item(L("☕ Поддержать проект…"), #selector(openSupport)))
        menu.addItem(.separator())
        pauseItem = item(L("Приостановить"), #selector(togglePause))
        menu.addItem(pauseItem)
        menu.addItem(.separator())
        menu.addItem(item(L("Выйти"), #selector(quit), key: "q"))
        statusItem.menu = menu
        updateStatusItem()
    }

    private func item(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
        i.target = self
        return i
    }

    private func updateStatusItem() {
        let name = settings.paused ? "pause.circle" : "text.magnifyingglass"
        let image = NSImage(systemSymbolName: name, accessibilityDescription: "Force Click Manager")
        image?.isTemplate = true
        statusItem?.button?.image = image
        statusItem?.button?.toolTip = settings.paused ? L("Force Click Manager приостановлено") : "Force Click Manager — \(settings.shortcut.displayString)"
        pauseItem?.state = settings.paused ? .on : .off
    }

    @objc private func openSettings() { WindowManager.shared.showSettings() }
    @objc private func openTest() { WindowManager.shared.showTest() }
    @objc private func openOnboarding() { WindowManager.shared.showOnboarding() }
    @objc private func togglePause() { settings.paused.toggle() }
    @objc private func quit() { NSApp.terminate(nil) }
}
