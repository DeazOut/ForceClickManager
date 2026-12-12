import SwiftUI
import AppKit

@MainActor
struct SettingsView: View {
    var body: some View {
        TabView {
            ActivationSettingsTab().tabItem { Label("Вызов", systemImage: "hand.tap") }
            ResultSettingsTab().tabItem { Label("Результат", systemImage: "text.bubble") }
            AnswerSettingsTab().tabItem { Label("Ответ", systemImage: "sparkles") }
            ExclusionsTab().tabItem { Label("Исключения", systemImage: "nosign") }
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
            Section("Способ вызова") {
                ActivationPicker()
            }
            Section("Сочетание клавиш") {
                HStack {
                    Text("Сочетание:")
                    ShortcutRecorder(shortcut: $settings.shortcut).frame(width: 260)
                }
                Text("Работает всегда — с любым способом вызова и на Mac без Force Touch.")
                    .font(.callout).foregroundStyle(.secondary)
                if HotkeyManager.shared.lastRegistrationFailed {
                    StatusRow(ok: false, text: "Это сочетание уже занято другой программой — выберите другое.")
                }
            }
            if settings.activation == .forceClickBuiltIn {
                Section("Встроенное распознавание сильного нажатия") {
                    Toggle("Не открывать системный словарь при сильном нажатии", isOn: $settings.suppressLookUp)
                    Text("Force Click Manager перехватывает сильное нажатие, и системное окно словаря не появляется. Касание тремя пальцами продолжает открывать системный словарь, если вы его так настроили.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    StatusRow(ok: diag.accessibilityGranted, text: diag.accessibilityGranted ? "Доступ «Универсальный доступ» есть" : "Нужен доступ «Универсальный доступ»")
                    StatusRow(ok: diag.forceMonitorRunning, text: diag.forceMonitorRunning ? "Распознаватель запущен" : "Распознаватель не запущен — нужно разрешение «Мониторинг ввода»")
                    HStack {
                        if !diag.accessibilityGranted { Button("Дать доступ…") { Permissions.requestAccessibility() } }
                        if !diag.forceMonitorRunning { Button("Открыть «Мониторинг ввода»") { Permissions.openInputMonitoring() } }
                        Button("Проверить жест…") { WindowManager.shared.showTest() }
                    }
                }
            }
            if settings.activation == .forceClickBTT {
                Section("Настройка BetterTouchTool") { BTTInstructions() }
            }
            if settings.activation == .forceClickBTT || (settings.activation == .forceClickBuiltIn && !settings.suppressLookUp) {
                Section("Системный словарь на трекпаде") { LookUpInstructions() }
            }
            Section("Общее") {
                Toggle("Запускать при входе в систему", isOn: Binding(
                    get: { settings.launchAtLogin }, set: { settings.launchAtLogin = $0 }))
                Toggle("Приостановить Force Click Manager", isOn: $settings.paused)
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
            Section("Что показывать после вызова") {
                ResultModePicker()
            }
            Section("Умные карточки") {
                Toggle("Определять тип текста под пальцем", isOn: $settings.smartCards)
                Text("Ссылка — мини-браузер, адрес — карта, сумма — в рублях по курсу ЦБ, «72°F» или «5 miles» — в привычных единицах, дата — «В Календарь», телефон и почта — позвонить или написать. Тип определяется на этом Mac мгновенно, без нейросети.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if settings.smartCards {
                    Toggle("Предпросмотр ссылок (страница загружается без cookies и входа в аккаунты)", isOn: $settings.linkPreview)
                    Toggle("Адреса на карте (адрес отправляется в Карты Apple)", isOn: $settings.mapPreview)
                    Toggle("Пересчёт валют по курсу ЦБ (загружается курс, ваш текст не отправляется)", isOn: $settings.currencyOnline)
                }
            }
            Section("Запрос для Google") {
                Picker("Шаблон", selection: Binding(
                    get: { SearchTemplatePreset.preset(for: settings.searchTemplate) },
                    set: { preset in
                        if let t = preset.template { settings.searchTemplate = t }
                        else {
                            if customTemplate.isEmpty { customTemplate = "{text} значение слова" }
                            settings.searchTemplate = customTemplate
                        }
                    })) {
                    ForEach(SearchTemplatePreset.allCases) { Text($0.title).tag($0) }
                }
                if SearchTemplatePreset.preset(for: settings.searchTemplate) == .custom {
                    TextField("Свой шаблон", text: Binding(
                        get: { settings.searchTemplate },
                        set: { settings.searchTemplate = $0; customTemplate = $0 }))
                    Text("{text} — слово или выделение, {language} — язык ответа.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                SearchPreview(template: settings.searchTemplate, language: settings.answerLanguage)
                Text("Этот же запрос открывает кнопка «Открыть в Google» в карточке.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Язык ответа") {
                Picker("Отвечать на языке", selection: $settings.answerLanguage) {
                    ForEach(AnswerLanguage.all, id: \.self) { Text($0).tag($0) }
                }
            }
        }
        .formStyle(.grouped)
    }
}

@MainActor
struct ResultModePicker: View {
    @ObservedObject var settings = AppSettings.shared

    var body: some View {
        Picker("Результат", selection: $settings.resultMode) {
            ForEach(ResultMode.allCases) { Text($0.title).tag($0) }
        }
        .pickerStyle(.radioGroup)
        switch settings.resultMode {
        case .card:
            Text("Компактная карточка возле слова с переводом или коротким объяснением. Источник ответа выбирается на вкладке «Ответ». \(settings.provider.destination(baseURL: settings.baseURL(for: settings.provider)))")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        case .google:
            Text("Откроется обычная страница поиска Google в вашем браузере. Текст отправляется в Google, и Google сам решает, показывать ли ИИ-обзор. Force Click Manager не читает страницу выдачи и не управляет браузером.")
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
            Text("Пример для «\(sample)»: \(q)").font(.callout)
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
            Section("Источник ответа для карточки") {
                ProviderSection()
            }
            Section("Контекст") {
                Toggle("Добавлять предложение вокруг слова", isOn: $settings.includeContext)
                Text("Помогает выбрать правильное значение многозначного слова. Передаётся не больше одного предложения и только в режиме «Показать ответ рядом». Документ целиком не читается.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Section("Приватность") {
                Text("История запросов не сохраняется. Исходный текст, ответы и ключи не записываются в журналы. Снимки экрана не делаются, буфер обмена меняется только кнопкой «Копировать ответ».")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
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
                    Menu("Добавить запущенное приложение") {
                        ForEach(runningApps, id: \.self) { id in
                            Button(Self.name(for: id)) {
                                if !settings.excludedBundleIDs.contains(id) { settings.excludedBundleIDs.append(id) }
                            }
                        }
                    }
                    .fixedSize()
                    Button("Удалить") {
                        if let s = selection { settings.excludedBundleIDs.removeAll { $0 == s } }
                        selection = nil
                    }
                    .disabled(selection == nil)
                    Button("Сбросить") { settings.excludedBundleIDs = AppSettings.defaultExcluded }
                }
            } header: {
                Text("В этих приложениях Force Click Manager ничего не читает и не отправляет")
            } footer: {
                Text("Поля паролей пропускаются во всех приложениях автоматически.")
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
