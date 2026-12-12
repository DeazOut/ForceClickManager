import SwiftUI
import AppKit

/// Строка статуса с галочкой или предупреждением.
@MainActor
struct StatusRow: View {
    let ok: Bool
    let text: String
    var body: some View {
        Label {
            Text(text).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .foregroundStyle(ok ? Color.green : Color.orange)
        }
    }
}

@MainActor
struct Steps: View {
    let items: [String]
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(items.enumerated()), id: \.offset) { i, s in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("\(i + 1).").monospacedDigit().foregroundStyle(.secondary)
                    Text(s).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

// MARK: - Способ вызова

@MainActor
struct ActivationPicker: View {
    @ObservedObject var settings = AppSettings.shared

    var body: some View {
        Picker("Способ вызова", selection: $settings.activation) {
            ForEach(ActivationMethod.allCases) { Text($0.title).tag($0) }
        }
        .pickerStyle(.radioGroup)
        Text(explanation)
            .font(.callout).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var explanation: String {
        switch settings.activation {
        case .forceClickBuiltIn:
            return "Наведите указатель на слово и сильно нажмите на трекпад до второго щелчка. Работает без сторонних программ: Force Click Manager перехватывает жест, и системный словарь не появляется. Проверьте на экране «Проверить жест»; если не сработает, выберите BetterTouchTool. Сочетание клавиш работает в любом случае."
        case .forceClickBTT:
            return "BetterTouchTool — отдельная платная утилита (есть бесплатный пробный период). Она надёжно ловит сильное нажатие и «нажимает» за вас сочетание клавиш Force Click Manager. Само приложение без неё полностью работает по сочетанию клавиш."
        case .hotkeyOnly:
            return "Наведите указатель на слово и нажмите сочетание клавиш. Подходит для любого Mac, в том числе без трекпада Force Touch."
        }
    }
}

@MainActor
struct BTTInstructions: View {
    @ObservedObject var settings = AppSettings.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Steps(items: [
                "Установите BetterTouchTool с сайта folivora.ai и откройте его.",
                "Слева выберите «Trackpad», вверху — «All Apps», нажмите «+» (Add New Trigger).",
                "Жест: Single Finger → «Single Finger FORCE Click».",
                "Действие: «Send Keyboard Shortcut» и нажмите \(settings.shortcut.displayString) (\(settings.shortcut.spelledOut)).",
                "Откройте «Проверить жест» и сильно нажмите на слово в TextEdit или Safari.",
            ])
            if let configured = settings.bttConfiguredShortcut, configured != settings.shortcut {
                Label("Сочетание изменилось. В BetterTouchTool сейчас назначено \(configured.displayString), а Force Click Manager ждёт \(settings.shortcut.displayString). Откройте жест Single Finger FORCE Click и замените действие на \(settings.shortcut.displayString).",
                      systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button(settings.bttConfiguredShortcut == settings.shortcut
                       ? "Назначено в BetterTouchTool ✓"
                       : "Я назначил(а) \(settings.shortcut.displayString) в BetterTouchTool") {
                    settings.bttConfiguredShortcut = settings.shortcut
                }
                .disabled(settings.bttConfiguredShortcut == settings.shortcut)
                Button("Открыть сайт BetterTouchTool") {
                    NSWorkspace.shared.open(URL(string: "https://folivora.ai")!)
                }
            }
        }
    }
}

@MainActor
struct LookUpInstructions: View {
    @State private var moved = Permissions.lookUpMovedToThreeFingerTap
    @State private var forceOn = Permissions.forceClickEnabled

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("По умолчанию сильное нажатие в macOS открывает системный словарь. Чтобы он не появлялся одновременно с Force Click Manager, перенесите его на касание тремя пальцами. Force Click Manager не меняет системные настройки само.")
                .fixedSize(horizontal: false, vertical: true)
            Steps(items: [
                "Системные настройки → Трекпад → «Выбор и нажатие».",
                "«Поиск и детекторы данных» → выберите «Касание тремя пальцами».",
                "«Сильное нажатие и тактильный отклик» оставьте включённым.",
            ])
            StatusRow(ok: moved, text: moved ? "Словарь перенесён на касание тремя пальцами" : "Словарь всё ещё открывается сильным нажатием (или настройка не прочиталась)")
            StatusRow(ok: forceOn, text: forceOn ? "Сильное нажатие включено" : "Сильное нажатие выключено — включите его в настройках трекпада")
            HStack {
                Button("Открыть настройки трекпада") { Permissions.openTrackpad() }
                Button("Обновить статус") {
                    moved = Permissions.lookUpMovedToThreeFingerTap
                    forceOn = Permissions.forceClickEnabled
                }
            }
        }
        .onAppear {
            moved = Permissions.lookUpMovedToThreeFingerTap
            forceOn = Permissions.forceClickEnabled
        }
    }
}

// MARK: - Источник ответа

@MainActor
struct ProviderSection: View {
    @ObservedObject var settings = AppSettings.shared
    var compact = false

    @State private var keyText = ""
    @State private var keySaved = false
    @State private var ollamaModels: [String] = []
    @State private var status: String?
    @State private var statusOK = false
    @State private var testing = false

    private var p: ProviderID { settings.provider }

    var body: some View {
        Picker("Источник ответа", selection: Binding(
            get: { settings.provider },
            set: { new in
                // Выбор облачного сервиса здесь — явное согласие на отправку текста.
                settings.grantConsent(new)
                settings.provider = new
                status = nil
                reloadKey()
            })) {
            ForEach(ProviderID.allCases) { Text($0.title).tag($0) }
        }

        Text(p.costNote).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        Label(p.destination(baseURL: settings.baseURL(for: p)),
              systemImage: p.isCloud ? "arrow.up.forward.app" : "lock.laptopcomputer")
            .font(.callout)
            .fixedSize(horizontal: false, vertical: true)

        switch p.kind {
        case .openAICompatible:
            if p == .custom {
                TextField("Адрес API", text: Binding(get: { settings.baseURL(for: p) }, set: { settings.setBaseURL($0, for: p) }),
                          prompt: Text("https://api.example.com/v1"))
            }
            HStack {
                TextField("Модель", text: Binding(get: { settings.model(for: p) }, set: { settings.setModel($0, for: p) }))
                if !p.suggestedModels.isEmpty {
                    Menu("Выбрать") {
                        ForEach(p.suggestedModels, id: \.self) { m in Button(m) { settings.setModel(m, for: p) } }
                    }.fixedSize()
                }
            }
            HStack {
                SecureField(p.needsKey ? "API-ключ" : "API-ключ (если нужен)", text: $keyText)
                Button("Вставить") {
                    // Читаем буфер обмена только по нажатию этой кнопки.
                    if let v = NSPasteboard.general.string(forType: .string) {
                        keyText = v.trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                }
                .help("Вставить ключ из буфера обмена")
                Button("Сохранить") {
                    keySaved = KeychainStore.setKey(keyText, for: p) && !keyText.isEmpty
                    status = keySaved ? "Ключ сохранён в Keychain." : "Ключ удалён."
                    statusOK = keySaved
                }
            }
            if keySaved { StatusRow(ok: true, text: "Ключ хранится в macOS Keychain") }
            if let url = p.keyPageURL {
                Link("Получить ключ", destination: url).font(.callout)
            }
        case .ollama:
            HStack {
                Picker("Модель", selection: Binding(get: { settings.model(for: .ollama) }, set: { settings.setModel($0, for: .ollama) })) {
                    if settings.model(for: .ollama).isEmpty { Text("не выбрана").tag("") }
                    ForEach(modelChoices, id: \.self) { Text($0).tag($0) }
                }
                Button("Обновить список") { Task { await loadOllama() } }
            }
            if !compact {
                TextField("Порт", value: $settings.ollamaPort, format: .number.grouping(.never))
                    .frame(maxWidth: 160)
            }
            Text("Запросы идут только на 127.0.0.1 и никогда не переключаются на облако. Модели не скачиваются автоматически.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        case .dictionary:
            EmptyView()
        }

        HStack {
            Button(testing ? "Проверяю…" : "Проверить соединение") { Task { await test() } }
                .disabled(testing)
            if let status {
                StatusRow(ok: statusOK, text: status)
            }
        }
        .onAppear {
            reloadKey()
            if p == .ollama { Task { await loadOllama() } }
        }
    }

    private var modelChoices: [String] {
        let current = settings.model(for: .ollama)
        var list = ollamaModels
        if !current.isEmpty, !list.contains(current) { list.insert(current, at: 0) }
        return list
    }

    private func reloadKey() {
        let k = KeychainStore.key(for: settings.provider)
        keyText = k ?? ""
        keySaved = k != nil
    }

    private func loadOllama() async {
        let client = OllamaClient(port: settings.ollamaPort, model: "")
        do {
            ollamaModels = try await client.listModels()
            if ollamaModels.isEmpty {
                status = AnswerError.ollamaNoModels.errorDescription
                statusOK = false
            } else {
                status = "Найдено моделей: \(ollamaModels.count)"
                statusOK = true
                if settings.model(for: .ollama).isEmpty { settings.setModel(ollamaModels[0], for: .ollama) }
            }
        } catch {
            ollamaModels = []
            status = (error as? AnswerError)?.errorDescription ?? error.localizedDescription
            statusOK = false
        }
    }

    /// Проверка на тестовом слове «serendipity» — пользовательский текст не отправляется.
    private func test() async {
        if p.kind == .openAICompatible, !keyText.isEmpty, KeychainStore.key(for: p) != keyText {
            keySaved = KeychainStore.setKey(keyText, for: p)
        }
        testing = true
        defer { testing = false }
        do {
            if p == .ollama {
                let models = try await OllamaClient(port: settings.ollamaPort, model: "").listModels()
                if models.isEmpty { throw AnswerError.ollamaNoModels }
                ollamaModels = models
            }
            let client = try AnswerProviderFactory.make(settings: settings)
            let a = try await client.answer(task: .auto, text: "serendipity", context: nil, language: settings.answerLanguage)
            status = "Работает: " + (a.count > 80 ? String(a.prefix(80)) + "…" : a)
            statusOK = true
        } catch {
            status = (error as? AnswerError)?.errorDescription ?? error.localizedDescription
            statusOK = false
        }
    }
}
