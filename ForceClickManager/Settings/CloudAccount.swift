import Foundation
import AppKit

/// Тариф Force Click Cloud. Лимиты должны совпадать с server/src/plans.js.
enum CloudPlan: String, Codable {
    case guest, free, pro, owner

    var title: String {
        switch self {
        case .guest: return L("Гость")
        case .free: return L("Бесплатный")
        case .pro: return "Pro"
        case .owner: return L("Владелец")
        }
    }

    /// Пересказ страниц через Cloud и снятые лимиты.
    var isPro: Bool { self == .pro || self == .owner }

    struct Limits: Equatable {
        var ai: Int
        var currency: Int
    }

    /// Значения по умолчанию, пока сервер не ответил.
    var defaultLimits: Limits {
        switch self {
        case .guest: return Limits(ai: 100, currency: CloudPlan.unlimited)
        case .free, .pro: return Limits(ai: CloudPlan.fairUse, currency: CloudPlan.unlimited)
        case .owner: return Limits(ai: CloudPlan.unlimited, currency: CloudPlan.unlimited)
        }
    }

    static let unlimited = 9999
    /// «Без лимита» для вошедших — при разумном использовании (защитный предел в сутки, как на сервере).
    static let fairUse = 500

    static func limitText(_ n: Int) -> String { n >= fairUse ? L("без лимита") : "\(n)" }
}

enum CloudLoginProvider: String, CaseIterable, Identifiable {
    case google, yandex
    var id: String { rawValue }
    var buttonTitle: String { self == .google ? L("Войти через Google") : L("Войти через Яндекс") }
    var name: String { self == .google ? "Google" : L("Яндекс") }
}

/// Тексты подсказок «войдите» / «Pro» — общие для карточки и настроек.
enum CloudUpsell {
    /// Лимит ответов кончился.
    static func answers(limit: Int, plan: CloudPlan) -> String {
        switch plan {
        case .guest:
            return LF("%@ ответов на сегодня закончились. Войдите — с аккаунтом ответы без лимита.", limit)
        case .free, .pro, .owner:
            return LF("Дневной предел ответов (%@) исчерпан. Завтра он обновится.", limit)
        }
    }

    /// Лимит пересчёта валют кончился.
    static func currency(limit: Int, plan: CloudPlan) -> String {
        switch plan {
        case .guest:
            return LF("Пересчёт валют: %@ в день без входа. Войдите — будет %@.", limit, CloudPlan.limitText(CloudPlan.free.defaultLimits.currency))
        default:
            return LF("Пересчёт валют: %@ в день. С Pro — без лимита.", limit)
        }
    }

    static var summary: String { L("Пересказ страниц — в Force Click Pro.") }
}

/// Запросы к Force Click Cloud: адрес, номер установки и токен входа.
enum CloudAPI {
    static var base: String {
        var b = CloudConfig.endpoint
        while b.hasSuffix("/") { b.removeLast() }
        return b
    }

    /// Случайный номер этой установки — только для подсчёта дневного лимита гостя.
    static var deviceID: String {
        let key = "cloudDeviceID"
        if let id = UserDefaults.standard.string(forKey: key), !id.isEmpty { return id }
        let id = UUID().uuidString
        UserDefaults.standard.set(id, forKey: key)
        return id
    }

    static func request(_ path: String, method: String = "GET", json: [String: Any]? = nil, timeout: TimeInterval = 15) throws -> URLRequest {
        guard let url = URL(string: base + path), url.scheme == "https" else { throw AnswerError.badURL }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = timeout
        req.setValue(deviceID, forHTTPHeaderField: "X-FCM-Device")
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        req.setValue(version, forHTTPHeaderField: "X-FCM-Version")
        if let token = CloudSession.token { req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let json {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: json)
        }
        return req
    }

    /// В России Cloudflare (а с ним и наш сервер) часто недоступен без VPN — подсказываем это русскоязычным и пользователям из РФ.
    static var showsRussiaVPNHint: Bool {
        Locale.current.region?.identifier == "RU" || Loc.code == "ru"
    }

    static var unreachableText: String {
        showsRussiaVPNHint
            ? L("Не удалось связаться с Force Click Cloud. В России сервер может быть недоступен без VPN — включите VPN или выберите другой источник в «Настройки → Ответ».")
            : L("Не удалось связаться с Force Click Cloud. Проверьте интернет или попробуйте позже.")
    }

    /// Запрос к серверу: обрыв, таймаут или сбой TLS — «сервер недоступен» (а не «нет интернета»), отсутствие сети — offline.
    static func transport(_ req: URLRequest, timeout: TimeInterval) async throws -> (Data, HTTPURLResponse) {
        do {
            let (data, resp) = try await HTTP.session(timeout: timeout).data(for: req)
            guard let http = resp as? HTTPURLResponse else { throw AnswerError.cloudUnreachable }
            return (data, http)
        } catch let e as URLError {
            switch e.code {
            case .cancelled: throw CancellationError()
            case .notConnectedToInternet, .dataNotAllowed: throw AnswerError.offline
            default: throw AnswerError.cloudUnreachable
            }
        }
    }

    static func send(_ req: URLRequest) async throws -> (Int, [String: Any]) {
        let (data, http) = try await transport(req, timeout: req.timeoutInterval)
        let obj = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        return (http.statusCode, obj)
    }

    static func plan(_ obj: [String: Any]) -> CloudPlan {
        CloudPlan(rawValue: obj["plan"] as? String ?? "") ?? .guest
    }

    enum Gate: Equatable {
        case allowed
        case denied(limit: Int, plan: CloudPlan)
    }

    /// Списывает одно использование функции (сейчас — "currency"). Без сети — разрешаем: офлайн-работу не ломаем.
    static func use(_ feature: String) async -> Gate {
        do {
            let (status, obj) = try await send(try request("/v1/use", method: "POST", json: ["feature": feature], timeout: 6))
            if status == 429, (obj["error"] as? String) == "daily_limit" {
                let p = plan(obj)
                return .denied(limit: obj["limit"] as? Int ?? p.defaultLimits.currency, plan: p)
            }
            return .allowed
        } catch {
            return .allowed
        }
    }
}

/// Токен входа в Keychain (отдельная запись, не путается с API-ключами).
enum CloudSession {
    private static let account = "cloud-session"

    static var token: String? {
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: KeychainStore.service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess,
              let data = out as? Data, let s = String(data: data, encoding: .utf8), !s.isEmpty
        else { return nil }
        return s
    }

    @discardableResult
    static func set(_ value: String?) -> Bool {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: KeychainStore.service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(base as CFDictionary)
        guard let value, !value.isEmpty else { return true }
        var add = base
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }
}

extension Notification.Name {
    /// Вход выполнен; object — строка с почтой или именем.
    static let cloudSignedIn = Notification.Name("ForceClickManager.cloudSignedIn")
}

/// Аккаунт Force Click Cloud: вход через браузер (Google, Яндекс), тариф и расход за сегодня.
@MainActor
final class CloudAccount: ObservableObject {
    static let shared = CloudAccount()

    @Published private(set) var plan: CloudPlan = .guest
    @Published private(set) var signedIn = CloudSession.token != nil
    @Published private(set) var email: String?
    @Published private(set) var name: String?
    @Published private(set) var proUntil: Date?
    @Published private(set) var limits = CloudPlan.guest.defaultLimits
    @Published private(set) var used = CloudPlan.Limits(ai: 0, currency: 0)
    @Published private(set) var providers: Set<CloudLoginProvider> = Set(CloudLoginProvider.allCases)
    @Published private(set) var prices = (monthly: "149 ₽", yearly: "1 190 ₽")
    /// Оплата Pro подключена на сервере.
    @Published private(set) var paymentsAvailable = false
    /// Дата следующего автосписания, если автопродление включено.
    @Published private(set) var nextCharge: Date?
    @Published private(set) var proPageURL = URL(string: CloudAPI.base + "/pro")!
    @Published private(set) var cabinetURL = URL(string: CloudAPI.base + "/account")!
    @Published private(set) var waitingForBrowser = false
    @Published private(set) var reachable = true
    @Published var errorText: String?

    private var pendingVerifier: String?

    var displayName: String { name ?? email ?? L("Аккаунт") }

    // MARK: Вход

    func signIn(_ provider: CloudLoginProvider) {
        let verifier = PKCE.verifier()
        pendingVerifier = verifier
        errorText = nil
        var c = URLComponents(string: CloudAPI.base + "/auth/" + provider.rawValue)!
        c.queryItems = [URLQueryItem(name: "app", value: "1"), URLQueryItem(name: "challenge", value: PKCE.challenge(verifier))]
        guard let url = c.url else { return }
        waitingForBrowser = true
        NSWorkspace.shared.open(url)
    }

    /// forceclickmanager://auth?code=… — возврат из браузера.
    @discardableResult
    func handle(url: URL) -> Bool {
        guard url.scheme?.lowercased() == "forceclickmanager", url.host?.lowercased() == "auth" else { return false }
        let code = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "code" }?.value
        guard let code, let verifier = pendingVerifier else {
            errorText = L("Не удалось войти. Попробуйте ещё раз.")
            waitingForBrowser = false
            return true
        }
        pendingVerifier = nil
        Task { await exchange(code: code, verifier: verifier) }
        return true
    }

    private func exchange(code: String, verifier: String) async {
        defer { waitingForBrowser = false }
        do {
            let (status, obj) = try await CloudAPI.send(try CloudAPI.request("/v1/auth/token", method: "POST", json: ["code": code, "verifier": verifier]))
            guard status == 200, let token = obj["token"] as? String, CloudSession.set(token) else {
                errorText = L("Не удалось войти. Попробуйте ещё раз.")
                return
            }
            signedIn = true
            await refresh()
            NotificationCenter.default.post(name: .cloudSignedIn, object: email ?? name)
        } catch {
            errorText = L("Не удалось войти. Попробуйте ещё раз.")
        }
    }

    func signOut() async {
        if CloudSession.token != nil {
            _ = try? await CloudAPI.send(try CloudAPI.request("/v1/logout", method: "POST", json: [:], timeout: 6))
        }
        CloudSession.set(nil)
        SavedStore.shared.reset()
        signedIn = false
        email = nil
        name = nil
        proUntil = nil
        plan = .guest
        limits = CloudPlan.guest.defaultLimits
        await refresh()
    }

    // MARK: Состояние

    func refresh() async {
        do {
            let (status, obj) = try await CloudAPI.send(try CloudAPI.request("/v1/me", timeout: 10))
            guard status == 200 else { reachable = false; return }
            reachable = true
            apply(me: obj)
        } catch {
            reachable = false
        }
    }

    func apply(me obj: [String: Any]) {
        let p = CloudAPI.plan(obj)
        plan = p
        let isSignedIn = obj["signedIn"] as? Bool ?? false
        if !isSignedIn, CloudSession.token != nil { CloudSession.set(nil) } // сессия удалена на сервере
        signedIn = isSignedIn
        email = obj["email"] as? String
        name = obj["name"] as? String
        if let s = obj["proUntil"] as? String { proUntil = ISO8601DateFormatter.withFractions.date(from: s) ?? ISO8601DateFormatter().date(from: s) } else { proUntil = nil }
        let l = obj["limits"] as? [String: Any] ?? [:]
        limits = CloudPlan.Limits(ai: l["ai"] as? Int ?? p.defaultLimits.ai, currency: l["currency"] as? Int ?? p.defaultLimits.currency)
        let u = obj["used"] as? [String: Any] ?? [:]
        used = CloudPlan.Limits(ai: u["ai"] as? Int ?? 0, currency: u["currency"] as? Int ?? 0)
        if let pr = obj["providers"] as? [String: Bool] {
            providers = Set(CloudLoginProvider.allCases.filter { pr[$0.rawValue] == true })
        }
        if let pr = obj["prices"] as? [String: Any] {
            if let m = pr["monthly"] as? String, let y = pr["yearly"] as? String { prices = (m, y) }
            paymentsAvailable = pr["available"] as? Bool ?? false
        }
        if let sub = obj["subscription"] as? [String: Any], let s = sub["nextChargeAt"] as? String {
            nextCharge = ISO8601DateFormatter.withFractions.date(from: s) ?? ISO8601DateFormatter().date(from: s)
        } else {
            nextCharge = nil
        }
        if let s = obj["proPage"] as? String, let url = URL(string: s), url.scheme == "https" { proPageURL = url }
        if let s = obj["cabinet"] as? String, let url = URL(string: s), url.scheme == "https" { cabinetURL = url }
    }

    /// Ответ сервера на запрос: обновляем остаток, не дожидаясь /v1/me.
    func noteAnswer(plan p: CloudPlan, remaining: Int?, limit: Int?) {
        plan = p
        if let limit { limits.ai = limit; if let remaining { used.ai = max(0, limit - remaining) } }
    }

    func openCabinet() { openSite(next: "account", fallback: cabinetURL) }

    /// Страница Force Click Pro с оплатой.
    func openPro() { openSite(next: "pro", fallback: proPageURL) }

    /// Вошедшего пользователя сайт узнаёт по одноразовой ссылке — входить второй раз в браузере не нужно.
    private func openSite(next: String, fallback: URL) {
        guard signedIn else { NSWorkspace.shared.open(fallback); return }
        Task {
            var url = fallback
            if let r = try? await CloudAPI.send(try CloudAPI.request("/v1/web-link", method: "POST", json: ["next": next], timeout: 8)),
               r.0 == 200, let s = r.1["url"] as? String, let u = URL(string: s), u.scheme == "https" {
                url = u
            }
            NSWorkspace.shared.open(url)
        }
    }
}

extension ISO8601DateFormatter {
    static let withFractions: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
}
