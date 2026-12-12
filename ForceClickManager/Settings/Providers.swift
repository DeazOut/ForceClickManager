import Foundation

/// Force Click Cloud — наш сервер на Cloudflare Workers (папка server/ в репозитории).
enum CloudConfig {
    /// Адрес сервера после `npx wrangler deploy`. Меняется только с выпуском новой версии приложения.
    static let endpoint = "https://force-click-cloud.deazout.workers.dev"
    /// Должен совпадать с DEVICE_DAILY в server/wrangler.jsonc.
    static let dailyLimit = 100
}

enum ProviderKind {
    case cloud
    case dictionary
    case openAICompatible
    case ollama
}

/// Куда уходит текст в режиме «Показать ответ рядом».
enum ProviderID: String, CaseIterable, Identifiable, Codable {
    case cloud
    case dictionary
    case zai
    case openrouter
    case ollama
    case openai
    case custom

    var id: String { rawValue }

    var kind: ProviderKind {
        switch self {
        case .cloud: return .cloud
        case .dictionary: return .dictionary
        case .ollama: return .ollama
        default: return .openAICompatible
        }
    }

    var title: String {
        switch self {
        case .cloud: return L("Force Click Cloud — бесплатно, без настройки")
        case .dictionary: return L("Словарь macOS (офлайн)")
        case .zai: return L("GLM-4.7-Flash от Z.ai — бесплатно")
        case .openrouter: return L("OpenRouter — бесплатные модели")
        case .ollama: return L("Ollama — локально на этом Mac")
        case .openai: return L("OpenAI — платно, по ключу")
        case .custom: return L("Другой OpenAI-совместимый сервис")
        }
    }

    var shortTitle: String {
        switch self {
        case .cloud: return "Force Click Cloud"
        case .dictionary: return L("Словарь macOS")
        case .zai: return "Z.ai"
        case .openrouter: return "OpenRouter"
        case .ollama: return "Ollama"
        case .openai: return "OpenAI"
        case .custom: return L("Свой сервис")
        }
    }

    var isCloud: Bool {
        switch self {
        case .dictionary, .ollama: return false
        default: return true
        }
    }

    var needsKey: Bool {
        switch self {
        case .zai, .openrouter, .openai: return true
        case .custom: return false // ключ необязателен
        case .cloud, .dictionary, .ollama: return false
        }
    }

    var defaultBaseURL: String {
        switch self {
        case .zai: return "https://api.z.ai/api/paas/v4"
        case .openrouter: return "https://openrouter.ai/api/v1"
        case .openai: return "https://api.openai.com/v1"
        case .custom: return "https://api.deepseek.com/v1"
        case .cloud: return CloudConfig.endpoint
        case .dictionary, .ollama: return ""
        }
    }

    /// Модели проверены по документации провайдеров в декабре 2026 г.; их можно сменить в настройках.
    var defaultModel: String {
        switch self {
        case .zai: return "glm-4.7-flash"
        case .openrouter: return "openrouter/free"
        case .openai: return "gpt-6-luna"
        case .custom: return "deepseek-chat"
        case .ollama: return ""
        case .cloud, .dictionary: return ""
        }
    }

    var suggestedModels: [String] {
        switch self {
        case .zai: return ["glm-4.7-flash", "glm-4.5-flash"]
        case .openrouter: return ["openrouter/free"]
        case .openai: return ["gpt-6-luna", "gpt-6.1-terra"]
        default: return []
        }
    }

    var keyPageURL: URL? {
        switch self {
        case .zai: return URL(string: "https://z.ai/manage-apikey/apikey-list")
        case .openrouter: return URL(string: "https://openrouter.ai/keys")
        case .openai: return URL(string: "https://platform.openai.com/api-keys")
        case .ollama: return URL(string: "https://ollama.com/download")
        default: return nil
        }
    }

    var costNote: String {
        switch self {
        case .cloud: return LF("Бесплатно и сразу — без ключей и установки. Ответы даёт сервер Force Click Manager; до %@ ответов в день на одном Mac.", CloudConfig.dailyLimit)
        case .dictionary: return L("Бесплатно, без интернета. Работает для отдельных слов и использует словари, включённые в приложении «Словарь».")
        case .zai: return L("Бесплатная модель китайской компании Zhipu AI. Нужен бесплатный ключ с сайта z.ai. Ограничение — один запрос одновременно.")
        case .openrouter: return L("Бесплатные модели через OpenRouter (около 50 запросов в день на бесплатном аккаунте). Нужен бесплатный ключ.")
        case .ollama: return L("Бесплатно и полностью локально. Нужно установить Ollama и скачать модель, например: ollama pull qwen3:4b")
        case .openai: return L("Платно: оплата за каждый запрос по тарифам OpenAI. Нужен ключ с привязанной оплатой.")
        case .custom: return L("Любой сервис с OpenAI-совместимым API (DeepSeek, Groq, LM Studio и др.).")
        }
    }

    /// Строка «куда уйдёт текст» для настроек и карточки.
    func destination(baseURL: String) -> String {
        switch self {
        case .cloud: return L("Слово и предложение вокруг отправляются на сервер Force Click Manager (Cloudflare Workers AI). Тексты не сохраняются.")
        case .dictionary: return L("Текст никуда не отправляется — используется словарь на этом Mac.")
        case .ollama: return L("Текст остаётся на этом Mac (Ollama, 127.0.0.1).")
        case .zai: return L("Текст отправляется в Z.ai (Zhipu AI) — api.z.ai.")
        case .openrouter: return L("Текст отправляется в OpenRouter и бесплатному провайдеру модели — они могут использовать запросы для обучения.")
        case .openai: return L("Текст отправляется в OpenAI — api.openai.com.")
        case .custom:
            let host = URL(string: baseURL)?.host ?? baseURL
            return LF("Текст отправляется на %@.", host.isEmpty ? L("указанный сервер") : host)
        }
    }

    /// Дополнительные поля запроса.
    var extraBody: [String: Any] {
        switch self {
        // У GLM-4.7 «размышление» включено по умолчанию — для коротких подсказок оно только замедляет ответ.
        case .zai: return ["thinking": ["type": "disabled"]]
        default: return [:]
        }
    }

    var extraHeaders: [String: String] {
        switch self {
        case .openrouter: return ["X-Title": "Chto Eto macOS"]
        default: return [:]
        }
    }
}

enum ResultMode: String, CaseIterable, Identifiable {
    case card
    case google

    var id: String { rawValue }

    var title: String {
        switch self {
        case .card: return L("Показать ответ рядом")
        case .google: return L("Открыть Google")
        }
    }
}

enum ActivationMethod: String, CaseIterable, Identifiable {
    case forceClickBuiltIn
    case forceClickBTT
    case hotkeyOnly

    var id: String { rawValue }

    var title: String {
        switch self {
        case .forceClickBuiltIn: return L("Сильное нажатие — встроенное (бесплатно, экспериментально)")
        case .forceClickBTT: return L("Сильное нажатие через BetterTouchTool")
        case .hotkeyOnly: return L("Только сочетание клавиш")
        }
    }

    var usesForceClick: Bool { self != .hotkeyOnly }
}

enum AnswerLanguage {
    /// «Как интерфейс» — отвечать на языке интерфейса.
    static let auto = "auto"
    /// Названия языков на них самих: так их понимает и человек, и модель.
    static let all = [
        "English", "Русский", "Español", "Deutsch", "Français", "简体中文", "繁體中文", "日本語", "한국어",
        "Português", "Italiano", "Türkçe", "Українська", "Беларуская", "Қазақ тілі", "Polski", "Nederlands",
        "Svenska", "Čeština", "Ελληνικά", "עברית", "العربية", "فارسی", "हिन्दी", "Bahasa Indonesia", "Tiếng Việt", "ไทย",
    ]

    static func name(forUI code: String) -> String {
        switch code {
        case "ru": return "Русский"
        case "es": return "Español"
        case "de": return "Deutsch"
        case "fr": return "Français"
        case "zh-Hans": return "简体中文"
        case "ja": return "日本語"
        case "ko": return "한국어"
        case "pt": return "Português"
        case "it": return "Italiano"
        case "tr": return "Türkçe"
        default: return "English"
        }
    }

    /// Пункт списка: «Как интерфейс (English)» или само название.
    static func title(_ value: String) -> String {
        value == auto ? LF("Как интерфейс (%@)", name(forUI: Loc.code)) : value
    }

    /// Сохранённое раньше значение («русский») может не совпадать с новым списком — показываем и его.
    static func options(including current: String) -> [String] {
        var list = [auto] + all
        if !list.contains(current) { list.insert(current, at: 1) }
        return list
    }
}
