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

    func showSettings() {
        settingsWindow = show(settingsWindow, title: "Настройки Force Click Manager") { AnyView(SettingsView()) }
    }

    func showTest() {
        DiagnosticsLog.shared.isTesting = true
        testWindow = show(testWindow, title: "Проверить жест") { AnyView(TestPanel()) }
    }

    func showOnboarding() {
        onboardingWindow = show(onboardingWindow, title: "Добро пожаловать в Force Click Manager") {
            AnyView(OnboardingView(onFinish: { [weak self] in self?.onboardingWindow?.close() }))
        }
    }

    private func show(_ existing: NSWindow?, title: String, content: () -> AnyView) -> NSWindow {
        // Пока открыто окно, приложение — обычная программа: есть в Dock и в ⌘Tab, работает меню «Правка».
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        if let w = existing {
            w.makeKeyAndOrderFront(nil)
            return w
        }
        let w = NSWindow(contentViewController: NSHostingController(rootView: content()))
        w.title = title
        w.styleMask = [.titled, .closable, .miniaturizable]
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
    private var statusItem: NSStatusItem!
    private var pauseItem: NSMenuItem!
    private var cancellables = Set<AnyCancellable>()
    private var permissionTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupMainMenu()
        setupStatusItem()
        QAReport.write("launch trusted=\(AXIsProcessTrusted()) activation=\(settings.activation.rawValue) mode=\(settings.resultMode.rawValue)")

        coordinator.openSettings = { WindowManager.shared.showSettings() }

        HotkeyManager.shared.handler = { [weak self] in self?.coordinator.invoke(source: .hotkey) }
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
        appMenu.addItem(item("Настройки…", #selector(openSettings), key: ","))
        appMenu.addItem(.separator())
        appMenu.addItem(NSMenuItem(title: "Скрыть Force Click Manager", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h"))
        appMenu.addItem(.separator())
        appMenu.addItem(item("Выйти", #selector(quit), key: "q"))
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Правка")
        edit.addItem(NSMenuItem(title: "Отменить", action: Selector(("undo:")), keyEquivalent: "z"))
        let redo = NSMenuItem(title: "Повторить", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(redo)
        edit.addItem(.separator())
        edit.addItem(NSMenuItem(title: "Вырезать", action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        edit.addItem(NSMenuItem(title: "Скопировать", action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        edit.addItem(NSMenuItem(title: "Вставить", action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        edit.addItem(NSMenuItem(title: "Выбрать все", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        editItem.submenu = edit
        main.addItem(editItem)

        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Окно")
        windowMenu.addItem(NSMenuItem(title: "Закрыть", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))
        windowMenu.addItem(NSMenuItem(title: "Свернуть", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m"))
        windowItem.submenu = windowMenu
        main.addItem(windowItem)

        NSApp.mainMenu = main
        NSApp.windowsMenu = windowMenu
    }

    // MARK: - Строка меню

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        let header = NSMenuItem(title: "Force Click Manager", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())
        menu.addItem(item("Настройки…", #selector(openSettings), key: ","))
        menu.addItem(item("Проверить жест…", #selector(openTest)))
        menu.addItem(item("Первоначальная настройка…", #selector(openOnboarding)))
        menu.addItem(.separator())
        pauseItem = item("Приостановить", #selector(togglePause))
        menu.addItem(pauseItem)
        menu.addItem(.separator())
        menu.addItem(item("Выйти", #selector(quit), key: "q"))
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
        statusItem?.button?.toolTip = settings.paused ? "Force Click Manager приостановлено" : "Force Click Manager — \(settings.shortcut.displayString)"
        pauseItem?.state = settings.paused ? .on : .off
    }

    @objc private func openSettings() { WindowManager.shared.showSettings() }
    @objc private func openTest() { WindowManager.shared.showTest() }
    @objc private func openOnboarding() { WindowManager.shared.showOnboarding() }
    @objc private func togglePause() { settings.paused.toggle() }
    @objc private func quit() { NSApp.terminate(nil) }
}
