import Foundation
import CoreServices
import os

/// Диагностика без пользовательских данных: исходный текст, ответы и ключи сюда не пишутся.
enum Log {
    static let app = Logger(subsystem: "com.deazout.ForceClickManager", category: "app")
    static let net = Logger(subsystem: "com.deazout.ForceClickManager", category: "net")
    static let ax = Logger(subsystem: "com.deazout.ForceClickManager", category: "ax")
}

enum AnswerError: LocalizedError, Equatable {
    case missingKey(String)
    case noConsent(String)
    case http(Int, String?)
    case offline
    case timeout
    case network(String)
    case empty
    case badURL
    case ollamaNotRunning(Int)
    case ollamaNoModels
    case ollamaModelNotChosen
    case dictionaryTooLong
    case dictionaryNotFound
    case cloudDailyLimit(Int)
    case cloudTooFast
    case cloudServiceLimit

    var errorDescription: String? {
        switch self {
        case .missingKey(let p):
            return LF("Не указан API-ключ для %@. Добавьте его в «Настройки → Ответ» или выберите другой источник.", p)
        case .noConsent(let p):
            return LF("Отправка текста в %@ не включена. Выберите этот сервис в «Настройки → Ответ».", p)
        case .http(let code, let msg):
            let detail = msg.map { ": \($0)" } ?? ""
            switch code {
            case 401, 403: return LF("Ключ не принят (%@)%@. Проверьте API-ключ в настройках.", code, detail)
            case 404: return LF("Модель или адрес не найдены (404)%@. Проверьте название модели.", detail)
            case 429: return LF("Слишком много запросов или исчерпан бесплатный лимит (429)%@. Подождите минуту или выберите другую модель.", detail)
            case 500...599: return LF("Сервер провайдера сейчас недоступен (%@). Попробуйте позже.", code)
            default: return LF("Ошибка сервера (%@)%@.", code, detail)
            }
        case .offline: return L("Нет подключения к интернету.")
        case .timeout: return L("Сервер не ответил вовремя.")
        case .network(let s): return LF("Сетевая ошибка: %@", s)
        case .empty: return L("Модель вернула пустой ответ.")
        case .badURL: return L("Неверный адрес сервиса в настройках.")
        case .ollamaNotRunning(let port):
            return LF("Ollama не отвечает на 127.0.0.1:%@. Запустите приложение Ollama или выполните в Терминале: ollama serve", port)
        case .ollamaNoModels:
            return L("В Ollama нет ни одной модели. Скачайте модель в Терминале, например: ollama pull qwen3:4b")
        case .ollamaModelNotChosen:
            return L("Не выбрана модель Ollama. Выберите её в «Настройки → Ответ».")
        case .dictionaryTooLong:
            return L("Словарь macOS понимает только отдельные слова. Для фраз выберите нейросеть в настройках.")
        case .dictionaryNotFound:
            return L("Слова нет во включённых словарях macOS. Включите нужные словари в приложении «Словарь» или выберите нейросеть.")
        case .cloudDailyLimit(let n):
            return LF("Бесплатные ответы на сегодня закончились (%@ в день). Завтра лимит обновится — или выберите другой источник в «Настройки → Ответ».", n)
        case .cloudTooFast:
            return L("Слишком много запросов подряд. Подождите минуту.")
        case .cloudServiceLimit:
            return L("Бесплатный сервер на сегодня перегружен. Попробуйте позже или выберите другой источник в «Настройки → Ответ».")
        }
    }

    var canRetry: Bool {
        switch self {
        case .dictionaryTooLong, .dictionaryNotFound, .missingKey, .noConsent, .ollamaModelNotChosen, .badURL, .cloudDailyLimit: return false
        default: return true
        }
    }
}

protocol AnswerProvider {
    func answer(task: AnswerTask, text: String, context: String?, language: String) async throws -> String
}

// MARK: - Общий HTTP

enum HTTP {
    static func session(timeout: TimeInterval) -> URLSession {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = timeout
        c.timeoutIntervalForResource = timeout
        c.urlCache = nil
        c.httpCookieStorage = nil
        return URLSession(configuration: c)
    }

    static func send(_ request: URLRequest, session: URLSession) async throws -> (Data, HTTPURLResponse) {
        do {
            let (data, resp) = try await session.data(for: request)
            guard let http = resp as? HTTPURLResponse else { throw AnswerError.network(L("нет ответа")) }
            return (data, http)
        } catch let e as URLError {
            switch e.code {
            case .cancelled: throw CancellationError()
            case .timedOut: throw AnswerError.timeout
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed: throw AnswerError.offline
            default: throw e
            }
        }
    }

    static func errorMessage(from data: Data) -> String? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let err = obj["error"] as? [String: Any], let m = err["message"] as? String { return String(m.prefix(160)) }
        if let m = obj["error"] as? String { return String(m.prefix(160)) }
        if let m = obj["message"] as? String { return String(m.prefix(160)) }
        return nil
    }
}

// MARK: - Force Click Cloud

/// Наш сервер на Cloudflare Workers: промпт собирается на сервере, ключи не нужны.
/// Отправляются задача, слово, предложение вокруг, язык ответа и анонимный номер устройства (для дневного лимита).
struct CloudClient: AnswerProvider {
    let endpoint: String
    var timeout: TimeInterval = 20

    /// Случайный номер этой установки — только для подсчёта дневного лимита на сервере.
    static var deviceID: String {
        let key = "cloudDeviceID"
        if let id = UserDefaults.standard.string(forKey: key), !id.isEmpty { return id }
        let id = UUID().uuidString
        UserDefaults.standard.set(id, forKey: key)
        return id
    }

    func answer(task: AnswerTask, text: String, context: String?, language: String) async throws -> String {
        var base = endpoint
        while base.hasSuffix("/") { base.removeLast() }
        guard let url = URL(string: base + "/v1/answer"), url.scheme == "https" else { throw AnswerError.badURL }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = timeout
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(Self.deviceID, forHTTPHeaderField: "X-FCM-Device")
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        req.setValue(version, forHTTPHeaderField: "X-FCM-Version")
        let body: [String: Any] = [
            "task": task.rawValue,
            "text": String(text.prefix(task == .summary ? 3500 : 500)),
            "context": String((context ?? "").prefix(800)),
            "language": language,
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, http) = try await HTTP.send(req, session: HTTP.session(timeout: timeout))
        let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        switch http.statusCode {
        case 200:
            guard let a = (obj?["answer"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !a.isEmpty else {
                throw AnswerError.empty
            }
            return a
        case 429:
            switch obj?["error"] as? String {
            case "too_fast": throw AnswerError.cloudTooFast
            case "service_limit": throw AnswerError.cloudServiceLimit
            default: throw AnswerError.cloudDailyLimit((obj?["limit"] as? Int) ?? CloudConfig.dailyLimit)
            }
        default:
            throw AnswerError.http(http.statusCode, HTTP.errorMessage(from: data))
        }
    }
}

// MARK: - OpenAI-совместимые (Z.ai, OpenRouter, OpenAI, свой сервис)

struct OpenAICompatibleClient: AnswerProvider {
    let providerName: String
    let baseURL: String
    let model: String
    let apiKey: String?
    var extraBody: [String: Any] = [:]
    var extraHeaders: [String: String] = [:]
    var timeout: TimeInterval = 25
    var maxTokens = 400

    func endpoint() throws -> URL {
        var base = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        if base.hasSuffix("/chat/completions") { base = String(base.dropLast("/chat/completions".count)) }
        guard let url = URL(string: base + "/chat/completions"), let scheme = url.scheme,
              scheme == "https" || scheme == "http", url.host != nil else { throw AnswerError.badURL }
        return url
    }

    func answer(task: AnswerTask, text: String, context: String?, language: String) async throws -> String {
        let messages = PromptBuilder.messages(task: task, text: text, context: context, language: language)
        return try await complete(messages: messages)
    }

    func complete(messages: [ChatMessage]) async throws -> String {
        var req = URLRequest(url: try endpoint())
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let apiKey, !apiKey.isEmpty { req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization") }
        for (k, v) in extraHeaders { req.setValue(v, forHTTPHeaderField: k) }

        var body: [String: Any] = [
            "model": model,
            "messages": messages.map { ["role": $0.role, "content": $0.content] },
            "max_completion_tokens": maxTokens,
            "stream": false,
        ]
        // Не все сервисы знают max_completion_tokens; дублируем старым полем, кроме OpenAI.
        if !(URL(string: baseURL)?.host?.contains("openai.com") ?? false) { body["max_tokens"] = maxTokens }
        for (k, v) in extraBody { body[k] = v }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, http) = try await HTTP.send(req, session: HTTP.session(timeout: timeout))
        Log.net.info("\(providerName, privacy: .public) статус \(http.statusCode)")
        guard (200..<300).contains(http.statusCode) else {
            throw AnswerError.http(http.statusCode, HTTP.errorMessage(from: data))
        }
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = obj["choices"] as? [[String: Any]],
              let msg = choices.first?["message"] as? [String: Any]
        else { throw AnswerError.empty }
        let content = (msg["content"] as? String) ?? ""
        let cleaned = PromptBuilder.cleanAnswer(content)
        guard !cleaned.isEmpty else { throw AnswerError.empty }
        return cleaned
    }
}

// MARK: - Ollama (только 127.0.0.1)

struct OllamaClient: AnswerProvider {
    let port: Int
    let model: String
    var timeout: TimeInterval = 60

    /// Адрес всегда loopback — локальный режим никогда не уходит в сеть и не переключается на облако.
    var base: URL { URL(string: "http://127.0.0.1:\(port)")! }

    func listModels() async throws -> [String] {
        var req = URLRequest(url: base.appendingPathComponent("api/tags"))
        req.timeoutInterval = 3
        let data: Data
        let http: HTTPURLResponse
        do {
            (data, http) = try await HTTP.send(req, session: HTTP.session(timeout: 3))
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw AnswerError.ollamaNotRunning(port)
        }
        guard http.statusCode == 200 else { throw AnswerError.http(http.statusCode, HTTP.errorMessage(from: data)) }
        let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        let list = (obj?["models"] as? [[String: Any]])?.compactMap { $0["name"] as? String } ?? []
        return list.sorted()
    }

    func answer(task: AnswerTask, text: String, context: String?, language: String) async throws -> String {
        guard !model.isEmpty else { throw AnswerError.ollamaModelNotChosen }
        let messages = PromptBuilder.messages(task: task, text: text, context: context, language: language)
        do {
            return try await chat(messages: messages, think: false)
        } catch AnswerError.http(400, let msg) where (msg ?? "").lowercased().contains("think") {
            // Старые версии Ollama или модели без режима размышления не понимают поле think.
            return try await chat(messages: messages, think: nil)
        }
    }

    private func chat(messages: [ChatMessage], think: Bool?) async throws -> String {
        var req = URLRequest(url: base.appendingPathComponent("api/chat"))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var body: [String: Any] = [
            "model": model,
            "messages": messages.map { ["role": $0.role, "content": $0.content] },
            "stream": false,
            "options": ["num_predict": 400],
        ]
        if let think { body["think"] = think }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let data: Data
        let http: HTTPURLResponse
        do {
            (data, http) = try await HTTP.send(req, session: HTTP.session(timeout: timeout))
        } catch let e as URLError where [.cannotConnectToHost, .cannotFindHost, .networkConnectionLost].contains(e.code) {
            throw AnswerError.ollamaNotRunning(port)
        }
        guard (200..<300).contains(http.statusCode) else {
            throw AnswerError.http(http.statusCode, HTTP.errorMessage(from: data))
        }
        let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        let content = ((obj?["message"] as? [String: Any])?["content"] as? String) ?? ""
        let cleaned = PromptBuilder.cleanAnswer(content)
        guard !cleaned.isEmpty else { throw AnswerError.empty }
        return cleaned
    }
}

// MARK: - Словарь macOS (офлайн)

struct DictionaryClient: AnswerProvider {
    static let maxLength = 700

    func answer(task: AnswerTask, text: String, context: String?, language: String) async throws -> String {
        let word = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !word.isEmpty, word.count <= 60, word.split(whereSeparator: \.isWhitespace).count <= 3 else {
            throw AnswerError.dictionaryTooLong
        }
        let ns = word as NSString
        guard let cf = DCSCopyTextDefinition(nil, word as CFString, CFRange(location: 0, length: ns.length)) else {
            throw AnswerError.dictionaryNotFound
        }
        let def = cf.takeRetainedValue() as String
        guard !def.isEmpty else { throw AnswerError.dictionaryNotFound }
        let clean = def.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        return clean.count > Self.maxLength ? String(clean.prefix(Self.maxLength)) + "…" : clean
    }
}

// MARK: - Фабрика

@MainActor
enum AnswerProviderFactory {
    static func make(settings: AppSettings) throws -> AnswerProvider {
        let p = settings.provider
        guard settings.hasConsent(p) else { throw AnswerError.noConsent(p.shortTitle) }
        switch p.kind {
        case .cloud:
            return CloudClient(endpoint: CloudConfig.endpoint)
        case .dictionary:
            return DictionaryClient()
        case .ollama:
            return OllamaClient(port: settings.ollamaPort, model: settings.model(for: .ollama))
        case .openAICompatible:
            let key = KeychainStore.key(for: p)
            if p.needsKey, key == nil { throw AnswerError.missingKey(p.shortTitle) }
            return OpenAICompatibleClient(
                providerName: p.shortTitle,
                baseURL: settings.baseURL(for: p),
                model: settings.model(for: p),
                apiKey: key,
                extraBody: p.extraBody,
                extraHeaders: p.extraHeaders
            )
        }
    }
}

/// Отчёт для ручного тестирования. Выключен по умолчанию; включается только командой
/// `defaults write com.deazout.ForceClickManager QAReportPath /путь/к/файлу` и выключается `defaults delete com.deazout.ForceClickManager QAReportPath`.
/// В обычной работе ничего не пишет.
enum QAReport {
    static var path: String? {
        let p = UserDefaults.standard.string(forKey: "QAReportPath") ?? ""
        return p.isEmpty ? nil : (p as NSString).expandingTildeInPath
    }

    static func write(_ line: String) {
        guard let path else { return }
        let stamp = ISO8601DateFormatter().string(from: Date())
        let data = Data("\(stamp) \(line)\n".utf8)
        if let h = FileHandle(forWritingAtPath: path) {
            h.seekToEndOfFile(); h.write(data); try? h.close()
        } else {
            FileManager.default.createFile(atPath: path, contents: data)
        }
    }
}
