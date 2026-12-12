import Foundation

/// Сочетание клавиш в формате Carbon: виртуальный код клавиши (не зависит от раскладки) и модификаторы.
struct Shortcut: Codable, Equatable {
    var keyCode: UInt32
    var modifiers: UInt32

    // Маски Carbon (Events.h)
    static let cmd: UInt32 = 0x0100
    static let shift: UInt32 = 0x0200
    static let option: UInt32 = 0x0800
    static let control: UInt32 = 0x1000

    /// ⌃⌥E по умолчанию: не пересекается с переключением раскладки (⌃Space / ⌃⌥Space)
    /// и системным словарём (⌃⌘D).
    static let `default` = Shortcut(keyCode: 14, modifiers: control | option)

    var hasRequiredModifier: Bool {
        modifiers & (Self.cmd | Self.option | Self.control) != 0
    }

    var modifierSymbols: String {
        var s = ""
        if modifiers & Self.control != 0 { s += "⌃" }
        if modifiers & Self.option != 0 { s += "⌥" }
        if modifiers & Self.shift != 0 { s += "⇧" }
        if modifiers & Self.cmd != 0 { s += "⌘" }
        return s
    }

    var keyName: String { Self.keyNames[keyCode] ?? LF("Клавиша %@", keyCode) }

    var displayString: String { modifierSymbols + keyName }

    /// Словесное описание для инструкции BetterTouchTool.
    var spelledOut: String {
        var parts: [String] = []
        if modifiers & Self.control != 0 { parts.append("Control") }
        if modifiers & Self.option != 0 { parts.append("Option") }
        if modifiers & Self.shift != 0 { parts.append("Shift") }
        if modifiers & Self.cmd != 0 { parts.append("Command") }
        parts.append(keyName)
        return parts.joined(separator: " + ")
    }

    /// Названия по физическому положению клавиш (американская раскладка) — так же их показывает BetterTouchTool.
    static let keyNames: [UInt32: String] = [
        0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V",
        11: "B", 12: "Q", 13: "W", 14: "E", 15: "R", 16: "Y", 17: "T",
        18: "1", 19: "2", 20: "3", 21: "4", 22: "6", 23: "5", 24: "=", 25: "9", 26: "7",
        27: "-", 28: "8", 29: "0", 30: "]", 31: "O", 32: "U", 33: "[", 34: "I", 35: "P",
        36: "↩", 37: "L", 38: "J", 39: "'", 40: "K", 41: ";", 42: "\\", 43: ",", 44: "/",
        45: "N", 46: "M", 47: ".", 48: "⇥", 49: L("Пробел"), 50: "`", 51: "⌫", 53: "Esc",
        96: "F5", 97: "F6", 98: "F7", 99: "F3", 100: "F8", 101: "F9", 103: "F11",
        105: "F13", 106: "F16", 107: "F14", 109: "F10", 111: "F12", 113: "F15",
        118: "F4", 120: "F2", 122: "F1", 123: "←", 124: "→", 125: "↓", 126: "↑",
    ]
}
