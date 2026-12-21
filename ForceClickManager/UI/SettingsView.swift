import SwiftUI
import AppKit

@MainActor
struct SettingsView: View {
    var body: some View {
        TabView {
            AccountSettingsTab().tabItem { Label(L("Аккаунт"), systemImage: "person.crop.circle") }
            ActivationSettingsTab().tabItem { Label(L("Вызов"), systemImage: "hand.tap") }
            ResultSettingsTab().tabItem { Label(L("Результат"), systemImage: "text.bubble") }
            AnswerSettingsTab().tabItem { Label(L("Ответ"), systemImage: "sparkles") }
            ExclusionsTab().tabItem { Label(L("Исключения"), systemImage: "nosign") }
        }
        .frame(width: 640, height: 600)
    }
}

// MARK: - Вызов

@MainActor
struct ActivationSettingsTab: View {
    @ObservedObject var settings = AppSettings.shared
    @ObservedObject var diag = DiagnosticsLog.shared

    var body: some View {
        Form {
            Section(L("Способ вызова")) {
                ActivationPicker()
            }
            Section(L("Сочетание клавиш")) {
                HStack {
                    Text(L("Сочетание:"))
                    ShortcutRecorder(shortcut: $settings.shortcut).frame(width: 260)
                }
                Text(L("Работает всегда — с любым способом вызова и на Mac без Force Touch."))
                    .font(.callout).foregroundStyle(.secondary)
                if HotkeyManager.shared.lastRegistrationFailed {
                    StatusRow(ok: false, text: L("Это сочетание уже занято другой программой — выберите другое."))
                }
            }
            if settings.activation == .forceClickBuiltIn {
                Section(L("Встроенное распознавание сильного нажатия")) {
                    Toggle(L("Не открывать системный словарь при сильном нажатии"), isOn: $settings.suppressLookUp)
                    Text(L("Force Click Manager перехватывает сильное нажатие, и системное окно словаря не появляется. Касание тремя пальцами продолжает открывать системный словарь, если вы его так настроили."))
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    StatusRow(ok: diag.accessibilityGranted, text: diag.accessibilityGranted ? L("Доступ «Универсальный доступ» есть") : L("Нужен доступ «Универсальный доступ»"))
                    StatusRow(ok: diag.forceMonitorRunning, text: diag.forceMonitorRunning ? L("Распознаватель запущен") : L("Распознаватель не запущен — нужно разрешение «Мониторинг ввода»"))
                    HStack {
                        if !diag.accessibilityGranted { Button(L("Дать доступ…")) { Permissions.requestAccessibility() } }
                        if !diag.forceMonitorRunning { Button(L("Открыть «Мониторинг ввода»")) { Permissions.openInputMonitoring() } }
                        Button(L("Проверить жест…")) { WindowManager.shared.showTest() }
                    }
                }
            }
            if settings.activation == .forceClickBTT {
                Section(L("Настройка BetterTouchTool")) { BTTInstructions() }
            }
            if settings.activation == .forceClickBTT || (settings.activation == .forceClickBuiltIn && !settings.suppressLookUp) {
                Section(L("Системный словарь на трекпаде")) { LookUpInstructions() }
            }
            Section(L("Общее")) {
                LanguagePicker()
                Toggle(L("Запускать при входе в систему"), isOn: Binding(
                    get: { settings.launchAtLogin }, set: { settings.launchAtLogin = $0 }))
                Toggle(L("Приостановить Force Click Manager"), isOn: $settings.paused)
                Toggle(L("Проверять обновления автоматически"), isOn: $settings.autoUpdate)
                HStack {
                    Text(LF("Версия %@", Updater.shared.currentVersion)).foregroundStyle(.secondary)
                    Spacer()
                    Button(L("Проверить обновления…")) { Updater.shared.check(userInitiated: true) }
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Результат

@MainActor
struct ResultSettingsTab: View {
    @ObservedObject var settings = AppSettings.shared
    @State private var customTemplate = ""

    var body: some View {
        Form {
            Section(L("Что показывать после вызова")) {
                ResultModePicker()
            }
            Section(L("Умные карточки")) {
                Toggle(L("Определять тип текста под пальцем"), isOn: $settings.smartCards)
                Text(L("Ссылка — мини-браузер, адрес — карта, сумма — в вашей валюте и ведущих валютах, «72°F» или «5 miles» — в привычных единицах, дата — «В Календарь», телефон и почта — позвонить или написать. Тип определяется на этом Mac мгновенно, без нейросети."))
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if settings.smartCards {
                    Toggle(L("Предпросмотр ссылок (страница загружается без cookies и входа в аккаунты)"), isOn: $settings.linkPreview)
                    Toggle(L("Адреса на карте (адрес отправляется в Карты Apple)"), isOn: $settings.mapPreview)
                    Toggle(L("Пересчёт валют (загружается только курс, ваш текст не отправляется)"), isOn: $settings.currencyOnline)
                }
            }
            Section(L("Запрос для Google")) {
                Picker(L("Шаблон"), selection: Binding(
                    get: { SearchTemplatePreset.preset(for: settings.searchTemplate) },
                    set: { preset in
                        if let t = preset.template { settings.searchTemplate = t }
                        else {
                            if customTemplate.isEmpty { customTemplate = L("{text} значение слова") }
                            settings.searchTemplate = customTemplate
                        }
                    })) {
                    ForEach(SearchTemplatePreset.allCases) { Text($0.title).tag($0) }
                }
                if SearchTemplatePreset.preset(for: settings.searchTemplate) == .custom {
                    TextField(L("Свой шаблон"), text: Binding(
                        get: { settings.searchTemplate },
                        set: { settings.searchTemplate = $0; customTemplate = $0 }))
                    Text(L("{text} — слово или выделение, {language} — язык ответа."))
                        .font(.caption).foregroundStyle(.secondary)
                }
                SearchPreview(template: SearchTemplatePreset.current(settings.searchTemplate), language: settings.effectiveAnswerLanguage)
                Text(L("Этот же запрос открывает кнопка «Открыть в Google» в карточке."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section(L("Язык ответа")) {
                Picker(L("Отвечать на языке"), selection: $settings.answerLanguage) {
                    ForEach(AnswerLanguage.options(including: settings.answerLanguage), id: \.self) { Text(AnswerLanguage.title($0)).tag($0) }
                }
                Text(L("Нейросеть отвечает на этом языке независимо от языка интерфейса и языка слова."))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

@MainActor
struct ResultModePicker: View {
    @ObservedObject var settings = AppSettings.shared

    var body: some View {
        Picker(L("Результат"), selection: $settings.resultMode) {
            ForEach(ResultMode.allCases) { Text($0.title).tag($0) }
        }
        .pickerStyle(.radioGroup)
        switch settings.resultMode {
        case .card:
            Text(LF("Компактная карточка возле слова с переводом или коротким объяснением. Источник ответа выбирается на вкладке «Ответ». %@", settings.provider.destination(baseURL: settings.baseURL(for: settings.provider))))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        case .google:
            Text(L("Откроется обычная страница поиска Google в вашем браузере. Текст отправляется в Google, и Google сам решает, показывать ли ИИ-обзор. Force Click Manager не читает страницу выдачи и не управляет браузером."))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

@MainActor
struct SearchPreview: View {
    let template: String
    let language: String

    var body: some View {
        let sample = "R&D"
        let q = SearchURLBuilder.query(template: template, text: sample, language: language)
        VStack(alignment: .leading, spacing: 2) {
            Text(LF("Пример для «%@»: %@", sample, q)).font(.callout)
            Text(SearchURLBuilder.url(forQuery: q)?.absoluteString ?? "—")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .lineLimit(2)
        }
    }
}

// MARK: - Ответ

@MainActor
struct AnswerSettingsTab: View {
    @ObservedObject var settings = AppSettings.shared

    var body: some View {
        Form {
            Section(L("Источник ответа для карточки")) {
                ProviderSection()
            }
            Section(L("Контекст")) {
                Toggle(L("Добавлять предложение вокруг слова"), isOn: $settings.includeContext)
                Text(L("Помогает выбрать правильное значение многозначного слова. Передаётся не больше одного предложения и только в режиме «Показать ответ рядом». Документ целиком не читается."))
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Section(L("Приватность")) {
                Text(L("История запросов не сохраняется. Исходный текст, ответы и ключи не записываются в журналы. Снимки экрана не делаются, буфер обмена меняется только кнопкой «Копировать ответ»."))
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Аккаунт

@MainActor
struct AccountSettingsTab: View {
    @ObservedObject var account = CloudAccount.shared

    var body: some View {
        Form {
            Section("Force Click Cloud") {
                HStack(alignment: .top) {
                    if account.signedIn {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(account.displayName).font(.headline)
                            if let e = account.email, e != account.displayName {
                                Text(e).foregroundStyle(.secondary)
                            }
                        }
                    } else {
                        Text(L("Вы не вошли."))
                    }
                    Spacer()
                    PlanBadge(plan: account.plan)
                }
                if !account.signedIn {
                    Text(LF("Без входа — %@ ответов нейросети в день, с аккаунтом — без лимита. Пересчёт валют всегда без лимита. Pro добавляет «Кратко» — пересказ страниц по ссылке.", CloudPlan.guest.defaultLimits.ai))
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    HStack {
                        ForEach(CloudLoginProvider.allCases) { p in
                            Button(p.buttonTitle) { account.signIn(p) }
                                .disabled(!account.providers.contains(p))
                        }
                    }
                    ForEach(CloudLoginProvider.allCases.filter { !account.providers.contains($0) }) { p in
                        Text(LF("Вход через %@ пока не настроен.", p.name)).font(.caption).foregroundStyle(.secondary)
                    }
                    if account.waitingForBrowser {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text(L("Жду подтверждения входа в браузере…")).foregroundStyle(.secondary)
                        }
                    }
                }
                if let e = account.errorText { StatusRow(ok: false, text: e) }
                if !account.reachable {
                    StatusRow(ok: false, text: CloudAPI.showsRussiaVPNHint
                        ? L("Сервер аккаунтов недоступен. В России он может открываться только через VPN.")
                        : L("Сервер аккаунтов недоступен."))
                }
            }
            Section(L("Сегодня")) {
                LabeledContent(L("Ответы нейросети"), value: "\(account.used.ai) / \(CloudPlan.limitText(account.limits.ai))")
                LabeledContent(L("Пересчёт валют"), value: "\(account.used.currency) / \(CloudPlan.limitText(account.limits.currency))")
                LabeledContent(L("Пересказ страниц"), value: account.plan.isPro ? L("включено") : L("только в Pro"))
                Text(L("Лимиты действуют только для Force Click Cloud. Свой источник ответов (Ollama, свой ключ) не ограничен."))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if account.plan != .owner {
                Section("Force Click Pro") {
                    if account.plan == .pro, let d = account.proUntil {
                        Text(LF("Pro действует до %@", Self.dateText(d))).bold()
                    }
                    if let d = account.nextCharge {
                        Text(LF("Автопродление включено, следующее списание — %@.", Self.dateText(d))).foregroundStyle(.secondary)
                    }
                    Text(LF("«Кратко» — пересказ страницы по ссылке в 3–4 предложениях — и новые функции Pro. %@ в месяц или %@ в год.", account.prices.monthly, account.prices.yearly))
                        .fixedSize(horizontal: false, vertical: true)
                    if account.paymentsAvailable {
                        Button(account.plan == .pro ? L("Продлить Pro…") : L("Оформить Pro…")) { account.openPro() }
                            .buttonStyle(.borderedProminent)
                    } else {
                        Button(L("Оплата скоро")) {}.disabled(true)
                    }
                }
            }
            Section {
                HStack {
                    if account.signedIn {
                        Button(L("Сохранённое…")) { WindowManager.shared.showSaved() }
                    }
                    Button(L("Личный кабинет…")) { account.openCabinet() }
                    Button(L("Обновить")) { Task { await account.refresh() } }
                    Spacer()
                    if account.signedIn {
                        Button(L("Выйти")) { Task { await account.signOut() } }
                    }
                }
                if CloudAPI.showsRussiaVPNHint {
                    Text(L("В России сайт Force Click Cloud (вход, личный кабинет и оплата) открывается только через VPN."))
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .formStyle(.grouped)
        .task { await account.refresh() }
    }

    static func dateText(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Loc.locale
        f.dateStyle = .long
        f.timeStyle = .none
        return f.string(from: d)
    }
}

struct PlanBadge: View {
    let plan: CloudPlan
    var body: some View {
        Text(plan.title)
            .font(.caption.bold())
            .padding(.horizontal, 8).padding(.vertical, 2)
            .background(Capsule().fill(plan.isPro ? Color.yellow : Color.secondary.opacity(0.2)))
            .foregroundStyle(plan.isPro ? Color.black : Color.primary)
    }
}

// MARK: - Исключения

@MainActor
struct ExclusionsTab: View {
    @ObservedObject var settings = AppSettings.shared
    @State private var selection: String?

    var body: some View {
        Form {
            Section {
                List(selection: $selection) {
                    ForEach(settings.excludedBundleIDs, id: \.self) { id in
                        HStack {
                            Text(Self.name(for: id))
                            Spacer()
                            Text(id).font(.caption).foregroundStyle(.secondary)
                        }.tag(id)
                    }
                }
                .frame(minHeight: 220)
                HStack {
                    Menu(L("Добавить запущенное приложение")) {
                        ForEach(runningApps, id: \.self) { id in
                            Button(Self.name(for: id)) {
                                if !settings.excludedBundleIDs.contains(id) { settings.excludedBundleIDs.append(id) }
                            }
                        }
                    }
                    .fixedSize()
                    Button(L("Удалить")) {
                        if let s = selection { settings.excludedBundleIDs.removeAll { $0 == s } }
                        selection = nil
                    }
                    .disabled(selection == nil)
                    Button(L("Сбросить")) { settings.excludedBundleIDs = AppSettings.defaultExcluded }
                }
            } header: {
                Text(L("В этих приложениях Force Click Manager ничего не читает и не отправляет"))
            } footer: {
                Text(L("Поля паролей пропускаются во всех приложениях автоматически."))
            }
        }
        .formStyle(.grouped)
    }

    private var runningApps: [String] {
        let ids = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { $0.bundleIdentifier }
            .filter { $0 != Bundle.main.bundleIdentifier }
        return Array(Set(ids)).sorted { Self.name(for: $0) < Self.name(for: $1) }
    }

    static func name(for bundleID: String) -> String {
        if let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first,
           let n = app.localizedName { return n }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        }
        return bundleID
    }
}
