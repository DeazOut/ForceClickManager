import AppKit
import Security

/// Автообновление через GitHub Releases.
///
/// Раз в сутки (и через несколько секунд после запуска) запрашивает последний релиз у api.github.com —
/// отправляется только обычный запрос без ваших данных. Если версия новее, предлагает обновиться:
/// скачивает DMG, проверяет, что приложение внутри подписано тем же сертификатом, что и установленное,
/// заменяет себя и перезапускается. Разрешение «Универсальный доступ» при этом сохраняется,
/// потому что подпись та же. Если заменить себя нельзя (сборка без постоянной подписи, запуск из DMG
/// или папки без прав записи), открывает страницу загрузки.
@MainActor
final class Updater {
    static let shared = Updater()

    private let settings = AppSettings.shared
    private var timer: Timer?
    private var checking = false
    private var progress: NSPanel?
    private static let skippedKey = "updateSkippedVersion"
    private static let lastCheckKey = "updateLastCheck"

    var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    func start() {
        // Первая проверка — через 8 секунд после запуска, дальше раз в сутки.
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in self?.scheduledCheck() }
        timer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.scheduledCheck() }
        }
    }

    private func scheduledCheck() {
        guard settings.autoUpdate else { return }
        let last = UserDefaults.standard.object(forKey: Self.lastCheckKey) as? Date ?? .distantPast
        guard Date().timeIntervalSince(last) > 20 * 3600 else { return }
        check(userInitiated: false)
    }

    /// userInitiated — из меню или настроек: тогда сообщаем и «у вас последняя версия», и ошибки.
    func check(userInitiated: Bool) {
        guard !checking else { return }
        checking = true
        Task {
            defer { checking = false }
            do {
                var req = URLRequest(url: UpdateLogic.latestReleaseAPI)
                req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
                req.setValue("ForceClickManager/\(currentVersion)", forHTTPHeaderField: "User-Agent")
                req.timeoutInterval = 15
                let (data, resp) = try await HTTP.session(timeout: 15).data(for: req)
                UserDefaults.standard.set(Date(), forKey: Self.lastCheckKey)
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                guard code == 200, let release = UpdateLogic.parseLatest(data) else {
                    // 404 — релизов ещё нет.
                    if userInitiated { upToDate() }
                    return
                }
                Log.app.info("update check: latest \(release.version, privacy: .public), current \(self.currentVersion, privacy: .public)")
                guard UpdateLogic.isNewer(release.version, than: currentVersion) else {
                    if userInitiated { upToDate() }
                    return
                }
                if !userInitiated, UserDefaults.standard.string(forKey: Self.skippedKey) == release.version { return }
                offer(release)
            } catch {
                if userInitiated { fail(error.localizedDescription, page: UpdateLogic.releasesPage) }
            }
        }
    }

    // MARK: - Диалоги

    private func alert(_ title: String, _ text: String, _ buttons: [String]) -> NSApplication.ModalResponse {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.icon = NSApp.applicationIconImage
        buttons.forEach { a.addButton(withTitle: $0) }
        return a.runModal()
    }

    private func upToDate() {
        _ = alert(L("У вас последняя версия"), LF("Force Click Manager %@ — самая новая версия.", currentVersion), [L("OK")])
    }

    private func fail(_ reason: String, page: URL) {
        let r = alert(L("Не удалось обновить"), LF("%@\n\nМожно скачать новую версию вручную со страницы релизов.", reason),
                      [L("Открыть страницу загрузки"), L("Закрыть")])
        if r == .alertFirstButtonReturn { NSWorkspace.shared.open(page) }
    }

    private func offer(_ release: ReleaseInfo) {
        let notes = UpdateLogic.plainNotes(release.notes, russian: Loc.code == "ru")
        var text = LF("Установлена версия %@.", currentVersion)
        if !notes.isEmpty { text += "\n\n" + notes }
        let r = alert(LF("Доступна новая версия Force Click Manager %@", release.version), text,
                      [L("Обновить и перезапустить"), L("Позже"), L("Пропустить эту версию")])
        switch r {
        case .alertFirstButtonReturn:
            Task { await install(release) }
        case .alertThirdButtonReturn:
            UserDefaults.standard.set(release.version, forKey: Self.skippedKey)
        default:
            break
        }
    }

    // MARK: - Установка

    private struct UpdateError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// Можно ли заменить себя на месте. Иначе — открываем страницу загрузки.
    private func selfUpdateBlocker() -> String? {
        let path = Bundle.main.bundleURL.path
        if path.contains("/AppTranslocation/") || path.hasPrefix("/Volumes/") {
            return L("Приложение запущено не из папки «Программы». Перетащите его в «Программы» и запустите оттуда.")
        }
        guard FileManager.default.isWritableFile(atPath: Bundle.main.bundleURL.deletingLastPathComponent().path) else {
            return L("Нет прав на запись в папку с приложением.")
        }
        guard let req = ownRequirement(), let s = requirementString(req), !s.contains("cdhash") else {
            return L("Эта сборка подписана без постоянного сертификата, поэтому проверить обновление нельзя.")
        }
        return nil
    }

    private func install(_ release: ReleaseInfo) async {
        guard let dmg = release.dmgURL, UpdateLogic.isTrustedDownload(dmg) else {
            NSWorkspace.shared.open(release.pageURL)
            return
        }
        if let blocker = selfUpdateBlocker() {
            fail(blocker, page: release.pageURL)
            return
        }
        showProgress(LF("Загружаю Force Click Manager %@…", release.version))
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("FCM-update-\(UUID().uuidString)")
        let mount = work.appendingPathComponent("mnt")
        var mounted = false
        defer {
            if mounted { _ = try? runSync("/usr/bin/hdiutil", ["detach", mount.path, "-force", "-quiet"]) }
            try? FileManager.default.removeItem(at: work)
        }
        do {
            try FileManager.default.createDirectory(at: mount, withIntermediateDirectories: true)
            var req = URLRequest(url: dmg)
            req.timeoutInterval = 120
            let (tmp, resp) = try await URLSession.shared.download(for: req)
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw UpdateError(message: L("Файл обновления не скачался.")) }
            let image = work.appendingPathComponent("update.dmg")
            try FileManager.default.moveItem(at: tmp, to: image)

            try await run("/usr/bin/hdiutil", ["attach", image.path, "-nobrowse", "-readonly", "-noautoopen", "-noverify", "-mountpoint", mount.path])
            mounted = true
            guard let newApp = try FileManager.default.contentsOfDirectory(at: mount, includingPropertiesForKeys: nil)
                .first(where: { $0.pathExtension == "app" }) else {
                throw UpdateError(message: L("В скачанном файле нет приложения."))
            }
            try verify(newApp, expectedVersion: release.version)

            let staged = work.appendingPathComponent("Force Click Manager.app")
            try await run("/usr/bin/ditto", [newApp.path, staged.path])
            _ = try? runSync("/usr/bin/xattr", ["-dr", "com.apple.quarantine", staged.path])
            _ = try? runSync("/usr/bin/hdiutil", ["detach", mount.path, "-force", "-quiet"])
            mounted = false

            let current = Bundle.main.bundleURL
            _ = try FileManager.default.replaceItemAt(current, withItemAt: staged)
            Log.app.info("update installed: \(release.version, privacy: .public)")
            hideProgress()
            relaunch(current)
        } catch {
            hideProgress()
            fail(error.localizedDescription, page: release.pageURL)
        }
    }

    /// Новое приложение должно быть целым и подписанным тем же сертификатом, что и установленное.
    private func verify(_ app: URL, expectedVersion: String) throws {
        let bundle = Bundle(url: app)
        guard bundle?.bundleIdentifier == Bundle.main.bundleIdentifier else {
            throw UpdateError(message: L("В скачанном файле другое приложение."))
        }
        if let v = bundle?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
           !UpdateLogic.isNewer(v, than: currentVersion), v != expectedVersion {
            throw UpdateError(message: L("В скачанном файле не новая версия."))
        }
        guard let req = ownRequirement() else { throw UpdateError(message: L("Не удалось прочитать подпись приложения.")) }
        var staticCode: SecStaticCode?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &staticCode) == errSecSuccess, let code = staticCode else {
            throw UpdateError(message: L("Не удалось прочитать подпись обновления."))
        }
        let flags = SecCSFlags(rawValue: UInt32(kSecCSCheckAllArchitectures) | UInt32(kSecCSStrictValidate) | UInt32(kSecCSCheckNestedCode))
        let status = SecStaticCodeCheckValidity(code, flags, req)
        guard status == errSecSuccess else {
            Log.app.error("update signature check failed: \(status)")
            throw UpdateError(message: L("Подпись обновления не совпадает с установленным приложением — обновление отменено."))
        }
    }

    private func ownRequirement() -> SecRequirement? {
        var selfCode: SecCode?
        guard SecCodeCopySelf([], &selfCode) == errSecSuccess, let code = selfCode else { return nil }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let s = staticCode else { return nil }
        var req: SecRequirement?
        guard SecCodeCopyDesignatedRequirement(s, [], &req) == errSecSuccess else { return nil }
        return req
    }

    private func requirementString(_ req: SecRequirement) -> String? {
        var str: CFString?
        guard SecRequirementCopyString(req, [], &str) == errSecSuccess else { return nil }
        return str as String?
    }

    /// Перезапуск: маленький процесс ждёт выхода и открывает новую версию.
    private func relaunch(_ app: URL) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "sleep 1; /usr/bin/open \"$0\"", app.path]
        try? p.run()
        NSApp.terminate(nil)
    }

    // MARK: - Процессы

    private func run(_ tool: String, _ args: [String]) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: tool)
            p.arguments = args
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            p.terminationHandler = { proc in
                if proc.terminationStatus == 0 { cont.resume() }
                else { cont.resume(throwing: UpdateError(message: LF("Ошибка установки (%@, код %@).", (tool as NSString).lastPathComponent, proc.terminationStatus))) }
            }
            do { try p.run() } catch { cont.resume(throwing: error) }
        }
    }

    @discardableResult
    private func runSync(_ tool: String, _ args: [String]) throws -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try p.run()
        p.waitUntilExit()
        return p.terminationStatus
    }

    // MARK: - Окно загрузки

    private func showProgress(_ text: String) {
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 340, height: 86), styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
        p.title = "Force Click Manager"
        p.level = .floating
        p.isReleasedWhenClosed = false
        let label = NSTextField(labelWithString: text)
        label.frame = NSRect(x: 20, y: 46, width: 300, height: 20)
        let bar = NSProgressIndicator(frame: NSRect(x: 20, y: 20, width: 300, height: 16))
        bar.isIndeterminate = true
        bar.style = .bar
        bar.startAnimation(nil)
        p.contentView?.addSubview(label)
        p.contentView?.addSubview(bar)
        p.center()
        p.orderFrontRegardless()
        progress = p
    }

    private func hideProgress() {
        progress?.orderOut(nil)
        progress = nil
    }
}
