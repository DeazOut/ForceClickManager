import Foundation
import Combine
import ServiceManagement
import Security

/// Предпочтения — в UserDefaults, секреты — в Keychain. История запросов не хранится.
@MainActor
final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    private let d = UserDefaults.standard

    private enum K {
        static let resultMode = "resultMode"
        static let activation = "activation"
        static let shortcut = "shortcut"
        static let bttShortcut = "bttConfiguredShortcut"
        static let searchTemplate = "searchTemplate"
        static let language = "answerLanguage"
        static let provider = "provider"
        static let models = "providerModels"
        static let baseURLs = "providerBaseURLs"
        static let ollamaPort = "ollamaPort"
        static let includeContext = "includeContext"
        static let excluded = "excludedBundleIDs"
        static let onboardingDone = "onboardingDone"
        static let paused = "paused"
        static let cloudConsent = "cloudConsentProviders"
        static let suppressLookUp = "suppressLookUp"
        static let smartCards = "smartCards"
        static let linkPreview = "linkPreview"
        static let mapPreview = "mapPreview"
        static let currencyOnline = "currencyOnline"
    }

    /// Раз в сутки проверять новую версию на GitHub (отправляется только запрос номера версии).
    @Published var autoUpdate: Bool { didSet { d.set(autoUpdate, forKey: "autoUpdate") } }

    /// Язык интерфейса: "system" или код ("en", "ru", "zh-Hans"…). Меню и окна перестраиваются сразу.
    @Published var uiLanguage: String {
        didSet {
            d.set(uiLanguage, forKey: Loc.defaultsKey)
            Loc.reset()
            NotificationCenter.default.post(name: .uiLanguageChanged, object: nil)
        }
    }

    /// Язык ответа для модели и шаблона Google: выбранный или — для «auto» — язык интерфейса.
    /// Только для съёмки скриншотов: язык ответа на время сеанса, без сохранения.
    static var answerLanguageOverride: String?

    var effectiveAnswerLanguage: String {
        if let o = Self.answerLanguageOverride { return o }
        return answerLanguage == AnswerLanguage.auto ? AnswerLanguage.name(forUI: Loc.code) : answerLanguage
    }

    @Published var resultMode: ResultMode { didSet { d.set(resultMode.rawValue, forKey: K.resultMode) } }
    @Published var activation: ActivationMethod { didSet { d.set(activation.rawValue, forKey: K.activation) } }
    @Published var shortcut: Shortcut { didSet { save(shortcut, K.shortcut) } }
    /// Сочетание, которое пользователь в последний раз назначил в BetterTouchTool.
    @Published var bttConfiguredShortcut: Shortcut? { didSet { save(bttConfiguredShortcut, K.bttShortcut) } }
    @Published var searchTemplate: String { didSet { d.set(searchTemplate, forKey: K.searchTemplate) } }
    @Published var answerLanguage: String { didSet { d.set(answerLanguage, forKey: K.language) } }
    @Published var provider: ProviderID { didSet { d.set(provider.rawValue, forKey: K.provider) } }
    @Published var models: [String: String] { didSet { d.set(models, forKey: K.models) } }
    @Published var baseURLs: [String: String] { didSet { d.set(baseURLs, forKey: K.baseURLs) } }
    @Published var ollamaPort: Int { didSet { d.set(ollamaPort, forKey: K.ollamaPort) } }
    @Published var includeContext: Bool { didSet { d.set(includeContext, forKey: K.includeContext) } }
    @Published var excludedBundleIDs: [String] { didSet { d.set(excludedBundleIDs, forKey: K.excluded) } }
    @Published var onboardingDone: Bool { didSet { d.set(onboardingDone, forKey: K.onboardingDone) } }
    @Published var paused: Bool { didSet { d.set(paused, forKey: K.paused) } }
    /// Облачные провайдеры, которые пользователь явно выбрал (согласился отправлять текст).
    @Published var cloudConsent: [String] { didSet { d.set(cloudConsent, forKey: K.cloudConsent) } }
    /// Не пускать сильное нажатие в системный словарь (только для встроенного распознавания).
    @Published var suppressLookUp: Bool { didSet { d.set(suppressLookUp, forKey: K.suppressLookUp) } }
    /// Умные карточки по типу текста: ссылка, адрес, сумма, единицы, дата, телефон, почта.
    @Published var smartCards: Bool { didSet { d.set(smartCards, forKey: K.smartCards) } }
    @Published var linkPreview: Bool { didSet { d.set(linkPreview, forKey: K.linkPreview) } }
    @Published var mapPreview: Bool { didSet { d.set(mapPreview, forKey: K.mapPreview) } }
    @Published var currencyOnline: Bool { didSet { d.set(currencyOnline, forKey: K.currencyOnline) } }

    static let defaultExcluded = [
        "com.1password.1password", "com.agilebits.onepassword7", "com.bitwarden.desktop",
        "com.apple.keychainaccess", "com.apple.Passwords",
    ]

    private init() {
        AppSettings.migrateFromOldName(UserDefaults.standard)
        resultMode = ResultMode(rawValue: d.string(forKey: K.resultMode) ?? "") ?? .card
        activation = ActivationMethod(rawValue: d.string(forKey: K.activation) ?? "") ?? .forceClickBuiltIn
        shortcut = Self.load(Shortcut.self, K.shortcut, from: d) ?? .default
        bttConfiguredShortcut = Self.load(Shortcut.self, K.bttShortcut, from: d)
        searchTemplate = d.string(forKey: K.searchTemplate) ?? "{text}"
        answerLanguage = d.string(forKey: K.language) ?? AnswerLanguage.auto
        uiLanguage = d.string(forKey: Loc.defaultsKey) ?? UILanguage.system.rawValue
        autoUpdate = d.object(forKey: "autoUpdate") as? Bool ?? true
        // Новым пользователям — Force Click Cloud: работает сразу, без ключей и установки.
        provider = ProviderID(rawValue: d.string(forKey: K.provider) ?? "") ?? .cloud
        models = d.dictionary(forKey: K.models) as? [String: String] ?? [:]
        baseURLs = d.dictionary(forKey: K.baseURLs) as? [String: String] ?? [:]
        let port = d.integer(forKey: K.ollamaPort)
        ollamaPort = port > 0 ? port : 11434
        includeContext = d.bool(forKey: K.includeContext)
        excludedBundleIDs = d.stringArray(forKey: K.excluded) ?? Self.defaultExcluded
        onboardingDone = d.bool(forKey: K.onboardingDone)
        paused = d.bool(forKey: K.paused)
        cloudConsent = d.stringArray(forKey: K.cloudConsent) ?? []
        suppressLookUp = d.object(forKey: K.suppressLookUp) as? Bool ?? true
        smartCards = d.object(forKey: K.smartCards) as? Bool ?? true
        linkPreview = d.object(forKey: K.linkPreview) as? Bool ?? true
        mapPreview = d.object(forKey: K.mapPreview) as? Bool ?? true
        currencyOnline = d.object(forKey: K.currencyOnline) as? Bool ?? true
    }

    // MARK: - Перенос настроек со старого имени («Что это?», ru.chtoeto.app)

    static let oldDomain = "ru.chtoeto.app"

    private static func migrateFromOldName(_ d: UserDefaults) {
        guard !d.bool(forKey: "migratedFromOldName") else { return }
        defer { d.set(true, forKey: "migratedFromOldName") }
        guard let old = d.persistentDomain(forName: oldDomain), !old.isEmpty else { return }
        for (k, v) in old where k != "QAReportPath" && d.object(forKey: k) == nil {
            d.set(v, forKey: k)
        }
        // Ключ API переносим только для выбранного облачного провайдера.
        if let raw = old["provider"] as? String, let p = ProviderID(rawValue: raw), p.needsKey,
           KeychainStore.key(for: p) == nil, let key = KeychainStore.key(for: p, service: KeychainStore.oldService) {
            KeychainStore.setKey(key, for: p)
        }
    }

    // MARK: - Провайдер

    func model(for p: ProviderID) -> String {
        let m = models[p.rawValue]?.trimmingCharacters(in: .whitespaces) ?? ""
        return m.isEmpty ? p.defaultModel : m
    }

    func setModel(_ m: String, for p: ProviderID) { models[p.rawValue] = m }

    func baseURL(for p: ProviderID) -> String {
        let u = baseURLs[p.rawValue]?.trimmingCharacters(in: .whitespaces) ?? ""
        return u.isEmpty ? p.defaultBaseURL : u
    }

    func setBaseURL(_ u: String, for p: ProviderID) { baseURLs[p.rawValue] = u }

    /// Force Click Cloud — собственный сервер приложения; куда уходит текст, показано в мастере и настройках.
    func hasConsent(_ p: ProviderID) -> Bool { p == .cloud || !p.isCloud || cloudConsent.contains(p.rawValue) }

    func grantConsent(_ p: ProviderID) {
        if !cloudConsent.contains(p.rawValue) { cloudConsent.append(p.rawValue) }
    }

    var destinationDescription: String {
        switch resultMode {
        case .google: return L("Текст отправляется в Google (откроется страница поиска в браузере).")
        case .card: return provider.destination(baseURL: baseURL(for: provider))
        }
    }

    // MARK: - Автозапуск

    var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            objectWillChange.send()
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                Log.app.error("Автозапуск: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    // MARK: - Кодирование

    private func save<T: Encodable>(_ value: T?, _ key: String) {
        if let value, let data = try? JSONEncoder().encode(value) { d.set(data, forKey: key) } else { d.removeObject(forKey: key) }
    }

    private static func load<T: Decodable>(_ type: T.Type, _ key: String, from d: UserDefaults) -> T? {
        guard let data = d.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }
}

/// API-ключи хранятся только в Keychain.
enum KeychainStore {
    static let service = "com.deazout.ForceClickManager.api-keys"

    static let oldService = "ru.chtoeto.app.api-keys"

    static func key(for provider: ProviderID, service: String = KeychainStore.service) -> String? {
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: provider.rawValue,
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
    static func setKey(_ value: String?, for provider: ProviderID) -> Bool {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: provider.rawValue,
        ]
        SecItemDelete(base as CFDictionary)
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmed.isEmpty else { return true }
        var add = base
        add[kSecValueData as String] = Data(trimmed.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }
}

extension Notification.Name {
    static let uiLanguageChanged = Notification.Name("ForceClickManager.uiLanguageChanged")
}
