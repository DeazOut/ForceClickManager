import AppKit
import Carbon.HIToolbox

/// Глобальное сочетание клавиш через Carbon RegisterEventHotKey.
/// Не требует разрешений и работает на любом Mac, в том числе без Force Touch.
/// Этим же сочетанием пользуется BetterTouchTool.
final class HotkeyManager {
    static let shared = HotkeyManager()

    var handler: (() -> Void)?
    private var hotKeyRef: EventHotKeyRef?
    private var eventHandler: EventHandlerRef?
    private(set) var lastRegistrationFailed = false

    @discardableResult
    func register(_ s: Shortcut) -> Bool {
        unregister()
        installHandlerIfNeeded()
        let id = EventHotKeyID(signature: OSType(0x43485445), id: 1) // 'CHTE'
        let status = RegisterEventHotKey(s.keyCode, s.modifiers, id, GetApplicationEventTarget(), 0, &hotKeyRef)
        lastRegistrationFailed = status != noErr
        if lastRegistrationFailed { Log.app.error("Не удалось зарегистрировать сочетание, код \(status)") }
        return !lastRegistrationFailed
    }

    func unregister() {
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef) }
        hotKeyRef = nil
    }

    private func installHandlerIfNeeded() {
        guard eventHandler == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, userData in
            guard let userData else { return noErr }
            let manager = Unmanaged<HotkeyManager>.fromOpaque(userData).takeUnretainedValue()
            DispatchQueue.main.async { manager.handler?() }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &eventHandler)
    }
}

/// Встроенное распознавание сильного нажатия (Force Click) поверх чужих окон.
/// Перехватчик событий работает в отдельном потоке и ловит переход давления на стадию 2.
/// Если включено «Не открывать системный словарь», событие глубокого нажатия и следующий за ним
/// жест Quick Look не доходят до приложения под указателем — системный словарь не появляется.
/// Работает ли это на конкретном Mac, показывает экран «Проверить жест».
final class ForceClickMonitor {
    var onForceClick: (() -> Void)?
    /// Для экрана проверки: смена стадии давления и процесс, которому адресовано событие.
    var onPressureEvent: ((Int, pid_t) -> Void)?
    /// Читается в потоке перехватчика; меняется из основного потока.
    var suppressSystemLookUp = true
    /// Сильное нажатие пришлось на ссылку: отпускание кнопки уводим за пределы экрана,
    /// чтобы браузер не перешёл по ссылке, пока открыт предпросмотр.
    var cancelNextClick = false

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var runLoop: CFRunLoop?
    private var thread: Thread?
    private var detector = ForceClickDetector()
    private var lastDeepPress: Double = -100
    private var lastStage = -1
    private let ownPid = getpid()

    var isRunning: Bool { tap != nil }

    static var hasInputMonitoringAccess: Bool { CGPreflightListenEventAccess() }

    @discardableResult
    func start() -> Bool {
        guard tap == nil else { return true }
        // 29 — жест трекпада (давление приходит в нём), 33 — Quick Look, 34 — давление.
        let mask: CGEventMask = (CGEventMask(1) << 29) | (CGEventMask(1) << 33) | (CGEventMask(1) << 34)
            | (CGEventMask(1) << CGEventType.leftMouseUp.rawValue)

        let callback: CGEventTapCallBack = { _, type, event, refcon in
            guard let refcon else { return Unmanaged.passUnretained(event) }
            let monitor = Unmanaged<ForceClickMonitor>.fromOpaque(refcon).takeUnretainedValue()
            return monitor.handle(type: type, event: event) ? Unmanaged.passUnretained(event) : nil
        }

        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: callback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            Log.app.error("Не удалось создать перехват событий для сильного нажатия")
            QAReport.write("forceMonitor tapCreate failed")
            return false
        }
        tap = port
        let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
        source = src
        let ready = DispatchSemaphore(value: 0)
        let t = Thread { [weak self] in
            let rl = CFRunLoopGetCurrent()
            self?.runLoop = rl
            CFRunLoopAddSource(rl, src, .commonModes)
            CGEvent.tapEnable(tap: port, enable: true)
            ready.signal()
            CFRunLoopRun()
        }
        t.name = "ForceClickManager.ForceClick"
        t.qualityOfService = .userInteractive
        t.start()
        thread = t
        _ = ready.wait(timeout: .now() + 1)
        QAReport.write("forceMonitor started suppress=\(suppressSystemLookUp)")
        return true
    }

    func stop() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let runLoop {
            if let source { CFRunLoopRemoveSource(runLoop, source, .commonModes) }
            CFRunLoopStop(runLoop)
        }
        tap = nil
        source = nil
        runLoop = nil
        thread = nil
        detector = ForceClickDetector()
    }

    /// Возвращает false, если событие нужно проглотить.
    private func handle(type: CGEventType, event: CGEvent) -> Bool {
        switch type.rawValue {
        case 0xFFFF_FFFE, 0xFFFF_FFFF: // отключено по тайм-ауту или пользователем — включаем снова
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return true
        case CGEventType.leftMouseUp.rawValue:
            detector.mouseUp()
            if cancelNextClick {
                cancelNextClick = false
                let age = (NSEvent(cgEvent: event)?.timestamp ?? 0) - lastDeepPress
                if age >= 0 && age < 5 { event.location = CGPoint(x: -30_000, y: -30_000) }
            }
            return true
        default:
            break
        }
        guard let ns = NSEvent(cgEvent: event) else { return true }
        let target = pid_t(truncatingIfNeeded: event.getIntegerValueField(.eventTargetUnixProcessID))

        if ns.type == .pressure {
            let stage = ns.stage
            let time = ns.timestamp
            if stage != lastStage {
                lastStage = stage
                QAReport.write("pressure stage=\(stage) raw=\(type.rawValue) own=\(target == ownPid)")
                let cb = onPressureEvent
                DispatchQueue.main.async { cb?(stage, target) }
            }
            if detector.pressure(stage: stage, time: time) {
                DispatchQueue.main.async { [weak self] in self?.onForceClick?() }
            }
            if stage >= 2 {
                lastDeepPress = time
                if suppressSystemLookUp && target != ownPid { return false }
            }
            return true
        }

        if ns.type == .quickLook {
            let nearPress = ns.timestamp - lastDeepPress < 1.5
            QAReport.write("quickLook raw=\(type.rawValue) nearPress=\(nearPress)")
            // Касание тремя пальцами (не после сильного нажатия) не трогаем.
            if suppressSystemLookUp && nearPress && target != ownPid { return false }
        }
        return true
    }
}
