import Foundation

enum ProviderKind {
    case dictionary
    case openAICompatible
    case ollama
}

/// Куда уходит текст в режиме «Показать ответ рядом».
enum ProviderID: String, CaseIterable, Identifiable, Codable {
    case dictionary
    case zai
    case openrouter
    case ollama
    case openai
    case custom

    var id: String { rawValue }

    var kind: ProviderKind {
        switch self {
        case .dictionary: return .dictionary
        case .ollama: return .ollama
        default: return .openAICompatible
        }
    }

    var title: String {
        switch self {
        case .dictionary: return "Словарь macOS (офлайн)"
        case .zai: return "GLM-4.7-Flash от Z.ai — бесплатно"
        case .openrouter: return "OpenRouter — бесплатные модели"
        case .ollama: return "Ollama — локально на этом Mac"
        case .openai: return "OpenAI — платно, по ключу"
        case .custom: return "Другой OpenAI-совместимый сервис"
        }
    }

    var shortTitle: String {
        switch self {
        case .dictionary: return "Словарь macOS"
        case .zai: return "Z.ai"
        case .openrouter: return "OpenRouter"
        case .ollama: return "Ollama"
        case .openai: return "OpenAI"
        case .custom: return "Свой сервис"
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
        case .dictionary, .ollama: return false
        }
    }

    var defaultBaseURL: String {
        switch self {
        case .zai: return "https://api.z.ai/api/paas/v4"
        case .openrouter: return "https://openrouter.ai/api/v1"
        case .openai: return "https://api.openai.com/v1"
        case .custom: return "https://api.deepseek.com/v1"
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
        case .dictionary: return ""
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
        case .dictionary: return "Бесплатно, без интернета. Работает для отдельных слов и использует словари, включённые в приложении «Словарь»."
        case .zai: return "Бесплатная модель китайской компании Zhipu AI. Нужен бесплатный ключ с сайта z.ai. Ограничение — один запрос одновременно."
        case .openrouter: return "Бесплатные модели через OpenRouter (около 50 запросов в день на бесплатном аккаунте). Нужен бесплатный ключ."
        case .ollama: return "Бесплатно и полностью локально. Нужно установить Ollama и скачать модель, например: ollama pull qwen3:4b"
        case .openai: return "Платно: оплата за каждый запрос по тарифам OpenAI. Нужен ключ с привязанной оплатой."
        case .custom: return "Любой сервис с OpenAI-совместимым API (DeepSeek, Groq, LM Studio и др.)."
        }
    }

    /// Строка «куда уйдёт текст» для настроек и карточки.
    func destination(baseURL: String) -> String {
        switch self {
        case .dictionary: return "Текст никуда не отправляется — используется словарь на этом Mac."
        case .ollama: return "Текст остаётся на этом Mac (Ollama, 127.0.0.1)."
        case .zai: return "Текст отправляется в Z.ai (Zhipu AI) — api.z.ai."
        case .openrouter: return "Текст отправляется в OpenRouter и бесплатному провайдеру модели — они могут использовать запросы для обучения."
        case .openai: return "Текст отправляется в OpenAI — api.openai.com."
        case .custom:
            let host = URL(string: baseURL)?.host ?? baseURL
            return "Текст отправляется на \(host.isEmpty ? "указанный сервер" : host)."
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
        case .card: return "Показать ответ рядом"
        case .google: return "Открыть Google"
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
        case .forceClickBuiltIn: return "Сильное нажатие — встроенное (бесплатно, экспериментально)"
        case .forceClickBTT: return "Сильное нажатие через BetterTouchTool"
        case .hotkeyOnly: return "Только сочетание клавиш"
        }
    }

    var usesForceClick: Bool { self != .hotkeyOnly }
}

enum AnswerLanguage {
    static let all = ["русский", "English", "українська", "беларуская", "қазақ тілі", "Deutsch", "Français", "Español", "中文"]
}
