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
/// Слушает системный поток событий (только чтение, ничего не блокирует) и ловит переход давления на стадию 2.
/// Работает ли это на конкретном Mac, показывает экран «Проверить жест».
final class ForceClickMonitor {
    var onForceClick: (() -> Void)?
    /// Для экрана проверки: сколько событий давления пришло из других приложений.
    var onPressureEvent: ((Int, pid_t) -> Void)?

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var detector = ForceClickDetector()

    var isRunning: Bool { tap != nil }

    static var hasInputMonitoringAccess: Bool { CGPreflightListenEventAccess() }

    @discardableResult
    func start() -> Bool {
        guard tap == nil else { return true }
        // 29 — NSEventTypeGesture (давление приходит как жест трекпада), 34 — NSEventTypePressure.
        let mask: CGEventMask = (CGEventMask(1) << 29) | (CGEventMask(1) << 34)
            | (CGEventMask(1) << CGEventType.leftMouseUp.rawValue)
            | (CGEventMask(1) << CGEventType.leftMouseDown.rawValue)

        let callback: CGEventTapCallBack = { _, type, event, refcon in
            if let refcon {
                let monitor = Unmanaged<ForceClickMonitor>.fromOpaque(refcon).takeUnretainedValue()
                monitor.handle(type: type, event: event)
            }
            return Unmanaged.passUnretained(event)
        }

        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: mask,
            callback: callback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            Log.app.error("Не удалось создать перехват событий для сильного нажатия")
            return false
        }
        tap = port
        source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        return true
    }

    func stop() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil
        source = nil
        detector = ForceClickDetector()
    }

    private func handle(type: CGEventType, event: CGEvent) {
        switch type.rawValue {
        case 0xFFFF_FFFE, 0xFFFF_FFFF: // отключено по тайм-ауту или пользователем — включаем снова
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return
        case CGEventType.leftMouseUp.rawValue:
            detector.mouseUp()
            return
        case CGEventType.leftMouseDown.rawValue:
            return
        default:
            break
        }
        guard let ns = NSEvent(cgEvent: event), ns.type == .pressure else { return }
        let stage = ns.stage
        let target = pid_t(truncatingIfNeeded: event.getIntegerValueField(.eventTargetUnixProcessID))
        onPressureEvent?(stage, target)
        if detector.pressure(stage: stage, time: ns.timestamp) {
            DispatchQueue.main.async { [weak self] in self?.onForceClick?() }
        }
    }
}
