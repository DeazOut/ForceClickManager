import Foundation

/// Готовые шаблоны поискового запроса.
enum SearchTemplatePreset: String, CaseIterable, Identifiable {
    case plain
    case whatIs
    case translate
    case custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .plain: return L("Только слово или выделение")
        case .whatIs: return L("Что такое … простыми словами")
        case .translate: return L("Переведи на …")
        case .custom: return L("Свой шаблон")
        }
    }

    var template: String? {
        switch self {
        case .plain: return "{text}"
        case .whatIs: return L("Что такое {text} простыми словами")
        case .translate: return L("Переведи на {language}: {text}")
        case .custom: return nil
        }
    }

    /// Ключ перевода шаблона — чтобы узнать шаблон, сохранённый на другом языке интерфейса.
    private var key: String? {
        switch self {
        case .plain: return "{text}"
        case .whatIs: return "Что такое {text} простыми словами"
        case .translate: return "Переведи на {language}: {text}"
        case .custom: return nil
        }
    }

    static func preset(for template: String) -> SearchTemplatePreset {
        allCases.first { p in p.key.map { Loc.variants($0).contains(template) } ?? false } ?? .custom
    }

    /// Шаблон для запроса: готовый — на текущем языке интерфейса, свой — как есть.
    static func current(_ stored: String) -> String {
        preset(for: stored).template ?? stored
    }
}

/// Строит адрес обычной страницы поиска Google.
enum SearchURLBuilder {
    static let maxTextLength = 500

    /// Только ASCII-символы, которые гарантированно безопасны в значении параметра.
    /// Всё остальное (пробел, кириллица, + & # = ? / %) кодируется как %XX.
    static let queryValueAllowed: CharacterSet = {
        CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
    }()

    /// Сжимает пробелы и переносы строк в одиночные пробелы.
    static func normalize(_ text: String) -> String {
        text.components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    /// Подставляет текст и язык в шаблон. Если в шаблоне нет {text}, текст добавляется в конец.
    static func query(template: String, text: String, language: String) -> String {
        var clean = normalize(text)
        if clean.count > maxTextLength { clean = String(clean.prefix(maxTextLength)) }
        guard !clean.isEmpty else { return "" }

        var tpl = template.trimmingCharacters(in: .whitespacesAndNewlines)
        if tpl.isEmpty { tpl = "{text}" }
        if !tpl.contains("{text}") { tpl += " {text}" }

        // Сначала язык, потом текст: так «{language}» внутри самого текста не будет заменён.
        return tpl
            .replacingOccurrences(of: "{language}", with: language)
            .replacingOccurrences(of: "{text}", with: clean)
    }

    /// Возвращает nil для пустого запроса — пустой запрос не должен открывать браузер.
    static func url(forQuery query: String) -> URL? {
        let q = normalize(query)
        guard !q.isEmpty,
              let encoded = q.addingPercentEncoding(withAllowedCharacters: queryValueAllowed)
        else { return nil }

        var components = URLComponents()
        components.scheme = "https"
        components.host = "www.google.com"
        components.path = "/search"
        components.percentEncodedQueryItems = [URLQueryItem(name: "q", value: encoded)]
        return components.url
    }

    static func url(template: String, text: String, language: String) -> URL? {
        url(forQuery: query(template: template, text: text, language: language))
    }
}
