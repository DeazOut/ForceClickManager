import Foundation

/// Язык интерфейса. «Как в системе» берёт первый поддерживаемый язык из настроек macOS, иначе английский.
enum UILanguage: String, CaseIterable, Identifiable {
    case system
    case en, ru, es, de, fr
    case zh = "zh-Hans"
    case ja, ko, pt, it, tr

    var id: String { rawValue }

    /// Название языка на нём самом — так его узнаёт любой пользователь.
    var nativeName: String {
        switch self {
        case .system: return L("Как в системе")
        case .en: return "English"
        case .ru: return "Русский"
        case .es: return "Español"
        case .de: return "Deutsch"
        case .fr: return "Français"
        case .zh: return "简体中文"
        case .ja: return "日本語"
        case .ko: return "한국어"
        case .pt: return "Português"
        case .it: return "Italiano"
        case .tr: return "Türkçe"
        }
    }
}

enum Loc {
    /// Порядок переводов в строках LocTable.rows (русский — сам ключ).
    static let order = ["en", "es", "de", "fr", "zh-Hans", "ja", "ko", "pt", "it", "tr"]
    static let defaultsKey = "uiLanguage"

    /// Для тестов: зафиксировать язык независимо от настроек Mac.
    static var override: String?

    private static var cached: String?

    /// Код текущего языка интерфейса: "ru", "en", "zh-Hans"…
    static var code: String {
        if let override { return override }
        // В автотестах — русский, как в исходных строках, независимо от языка Mac.
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil { return "ru" }
        if let cached { return cached }
        let choice = UILanguage(rawValue: UserDefaults.standard.string(forKey: defaultsKey) ?? "system") ?? .system
        let c = resolve(choice)
        cached = c
        return c
    }

    /// Вызывается после смены языка в настройках.
    static func reset() { cached = nil }

    static func resolve(_ choice: UILanguage, preferred: [String] = Locale.preferredLanguages) -> String {
        if choice != .system { return choice.rawValue }
        for p in preferred {
            let lang = p.lowercased()
            if lang.hasPrefix("zh") { return "zh-Hans" }
            let base = String(lang.prefix { $0 != "-" && $0 != "_" })
            if base == "ru" || order.contains(base) { return base }
            // Украинский, белорусский, казахский интерфейс — ближе всего русский.
            if ["uk", "be", "kk", "ky", "uz", "tg", "hy", "az"].contains(base) { return "ru" }
        }
        return "en"
    }

    /// Локаль для чисел и дат: язык интерфейса + регион Mac («1 200,5» по-русски, «1,200.5» по-английски).
    /// Только для съёмки скриншотов: регион для чисел и дат.
    static var regionOverride: String?

    static var locale: Locale {
        let region = regionOverride ?? Locale.current.region?.identifier
        let lang = code == "zh-Hans" ? "zh-Hans" : code
        return Locale(identifier: region.map { "\(lang)_\($0)" } ?? lang)
    }

    /// Перевод строки. Ключ — русский текст. Нет перевода на этот язык → английский → русский.
    static func t(_ key: String) -> String {
        let c = code
        if c == "ru" { return key }
        guard let row = LocTable.rows[key] else { return key }
        if let i = order.firstIndex(of: c), i < row.count, !row[i].isEmpty { return row[i] }
        return row.first.flatMap { $0.isEmpty ? nil : $0 } ?? key
    }

    /// Все варианты строки на всех языках — чтобы узнать сохранённый шаблон после смены языка.
    static func variants(_ key: String) -> [String] {
        [key] + (LocTable.rows[key] ?? []).filter { !$0.isEmpty }
    }

    /// Подстановка параметров: %@ по порядку или %1$@, %2$@ — если в переводе другой порядок слов.
    static func format(_ template: String, _ args: [Any]) -> String {
        let strings = args.map { "\($0)" }
        var out = ""
        var next = 0
        var i = template.startIndex
        while i < template.endIndex {
            let c = template[i]
            if c == "%" {
                let rest = template[template.index(after: i)...]
                if rest.hasPrefix("@") {
                    out += next < strings.count ? strings[next] : ""
                    next += 1
                    i = template.index(i, offsetBy: 2)
                    continue
                }
                if let d = rest.first, d.isNumber, rest.dropFirst().hasPrefix("$@"), let n = Int(String(d)) {
                    out += (n >= 1 && n <= strings.count) ? strings[n - 1] : ""
                    i = template.index(i, offsetBy: 4)
                    continue
                }
            }
            out.append(c)
            i = template.index(after: i)
        }
        return out
    }
}

/// Строка интерфейса на выбранном языке.
func L(_ key: String) -> String { Loc.t(key) }

/// Строка интерфейса с параметрами: LF("Найдено моделей: %@", 3).
func LF(_ key: String, _ args: Any...) -> String { Loc.format(Loc.t(key), args) }
