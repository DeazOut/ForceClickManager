import AppKit
import SwiftUI

/// Поле записи сочетания клавиш: нажмите на кнопку, затем нужное сочетание. Esc — отмена.
@MainActor
struct ShortcutRecorder: NSViewRepresentable {
    @Binding var shortcut: Shortcut

    func makeNSView(context: Context) -> RecorderButton {
        let b = RecorderButton()
        b.shortcut = shortcut
        b.onChange = { s in shortcut = s }
        return b
    }

    func updateNSView(_ nsView: RecorderButton, context: Context) {
        nsView.onChange = { s in shortcut = s }
        if !nsView.isRecording { nsView.shortcut = shortcut }
    }
}

final class RecorderButton: NSButton {
    var shortcut = Shortcut.default { didSet { updateTitle() } }
    var onChange: ((Shortcut) -> Void)?
    private(set) var isRecording = false

    init() {
        super.init(frame: .zero)
        bezelStyle = .rounded
        target = self
        action = #selector(startRecording)
        updateTitle()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }

    @objc private func startRecording() {
        isRecording = true
        // Пока идёт запись, глобальное сочетание отключено, чтобы оно не сработало.
        HotkeyManager.shared.unregister()
        title = L("Нажмите сочетание… (Esc — отмена)")
        window?.makeFirstResponder(self)
    }

    private func stopRecording() {
        guard isRecording else { return }
        isRecording = false
        updateTitle()
        HotkeyManager.shared.register(shortcut)
    }

    override func keyDown(with event: NSEvent) {
        guard isRecording else { super.keyDown(with: event); return }
        if event.keyCode == 53 { stopRecording(); return }
        let f = event.modifierFlags
        var mods: UInt32 = 0
        if f.contains(.command) { mods |= Shortcut.cmd }
        if f.contains(.option) { mods |= Shortcut.option }
        if f.contains(.control) { mods |= Shortcut.control }
        if f.contains(.shift) { mods |= Shortcut.shift }
        let s = Shortcut(keyCode: UInt32(event.keyCode), modifiers: mods)
        guard s.hasRequiredModifier else {
            NSSound.beep()
            title = L("Нужен ⌘, ⌥ или ⌃ — попробуйте ещё раз")
            return
        }
        shortcut = s
        stopRecording()
        onChange?(s)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if isRecording, event.type == .keyDown { keyDown(with: event); return true }
        return super.performKeyEquivalent(with: event)
    }

    override func resignFirstResponder() -> Bool {
        stopRecording()
        return super.resignFirstResponder()
    }

    private func updateTitle() { title = shortcut.displayString }
}
