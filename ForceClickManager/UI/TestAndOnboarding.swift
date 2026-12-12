import SwiftUI
import AppKit

// MARK: - Проверить жест

@MainActor
struct TestPanel: View {
    @ObservedObject var diag = DiagnosticsLog.shared
    @ObservedObject var settings = AppSettings.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Проверка вызова").font(.title2.bold())
            Text("Пока это окно открыто, вызовы только записываются — ничего не отправляется и не открывается.")
                .foregroundStyle(.secondary)
            Steps(items: [
                "Откройте TextEdit или Safari (не это окно).",
                "Наведите указатель на слово.",
                settings.activation.usesForceClick
                    ? "Сильно нажмите на трекпад до второго щелчка — или нажмите \(settings.shortcut.displayString)."
                    : "Нажмите \(settings.shortcut.displayString).",
            ])
            GroupBox {
                VStack(alignment: .leading, spacing: 6) {
                    StatusRow(ok: diag.accessibilityGranted, text: diag.accessibilityGranted ? "Доступ «Универсальный доступ» есть" : "Нет доступа «Универсальный доступ» — слово не прочитать")
                    StatusRow(ok: !HotkeyManager.shared.lastRegistrationFailed, text: "Сочетание \(settings.shortcut.displayString) \(HotkeyManager.shared.lastRegistrationFailed ? "занято другой программой" : "зарегистрировано")")
                    switch settings.activation {
                    case .forceClickBuiltIn:
                        StatusRow(ok: diag.forceMonitorRunning, text: diag.forceMonitorRunning ? "Встроенный распознаватель запущен" : "Встроенный распознаватель не запущен")
                        StatusRow(ok: diag.pressureEvents > 0, text: "События давления из других окон: \(diag.pressureEvents) (последняя стадия: \(diag.lastStage))")
                        Text("Если при сильном нажатии в другом окне счётчик не растёт, macOS не отдаёт этот жест на вашем Mac — выберите BetterTouchTool или сочетание клавиш.")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    case .forceClickBTT:
                        Text("BetterTouchTool должен отправлять \(settings.shortcut.displayString). Вызов появится ниже с источником «сочетание клавиш».")
                            .font(.caption).foregroundStyle(.secondary)
                    case .hotkeyOnly:
                        EmptyView()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Text("Журнал вызовов").font(.headline)
                Spacer()
                Button("Очистить") { diag.clear() }
            }
            List(diag.entries) { e in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Image(systemName: e.success ? "checkmark.circle.fill" : "questionmark.circle")
                            .foregroundStyle(e.success ? Color.green : Color.orange)
                        Text(e.date.formatted(date: .omitted, time: .standard)).monospacedDigit()
                        Text(e.source.rawValue).foregroundStyle(.secondary)
                    }
                    Text(e.summary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(minHeight: 160)
            Text("Записи нет — не срабатывает жест или сочетание. Запись есть, но «Текст не найден» — приложение не отдаёт текст: выделите его и повторите.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(20)
        .frame(width: 560, height: 620)
        .onAppear { diag.isTesting = true }
    }
}

// MARK: - Первый запуск

@MainActor
struct OnboardingView: View {
    @ObservedObject var settings = AppSettings.shared
    @ObservedObject var diag = DiagnosticsLog.shared
    @State private var step = 0
    var onFinish: () -> Void

    private let titles = ["Как вызывать", "Разрешение", "Что показывать", "Проверка"]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                ForEach(0..<titles.count, id: \.self) { i in
                    Text("\(i + 1). \(titles[i])")
                        .font(.callout.weight(i == step ? .semibold : .regular))
                        .foregroundStyle(i == step ? Color.primary : Color.secondary)
                    if i < titles.count - 1 { Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary) }
                }
            }
            .padding([.horizontal, .top], 20)
            .padding(.bottom, 10)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) { page }
                    .padding(20)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            HStack {
                if step > 0 { Button("Назад") { step -= 1 } }
                Spacer()
                if step < titles.count - 1 {
                    Button("Далее") { step += 1 }.keyboardShortcut(.defaultAction)
                } else {
                    Button("Готово") { finish() }.keyboardShortcut(.defaultAction)
                }
            }
            .padding(16)
        }
        .frame(width: 620, height: 640)
        .onChange(of: step) { s in diag.isTesting = (s == titles.count - 1) }
    }

    @ViewBuilder private var page: some View {
        switch step {
        case 0:
            Text("Force Click Manager объясняет или переводит слово под указателем.").font(.title3.bold())
            ActivationPicker()
            HStack {
                Text("Сочетание клавиш:")
                ShortcutRecorder(shortcut: $settings.shortcut).frame(width: 240)
            }
            if settings.activation == .forceClickBTT {
                GroupBox("BetterTouchTool") { BTTInstructions().frame(maxWidth: .infinity, alignment: .leading) }
            }
            if settings.activation == .forceClickBuiltIn {
                Toggle("Не открывать системный словарь при сильном нажатии", isOn: $settings.suppressLookUp)
            }
            if settings.activation == .forceClickBTT || (settings.activation == .forceClickBuiltIn && !settings.suppressLookUp) {
                GroupBox("Системный словарь на трекпаде") { LookUpInstructions().frame(maxWidth: .infinity, alignment: .leading) }
            }
        case 1:
            Text("Разрешите читать текст под указателем").font(.title3.bold())
            Text("macOS попросит включить Force Click Manager в «Конфиденциальность и безопасность → Универсальный доступ». Это нужно, чтобы узнать слово под указателем через Accessibility API. Приложение читает только небольшой фрагмент в точке вызова, не делает снимков экрана и не трогает буфер обмена.")
                .fixedSize(horizontal: false, vertical: true)
            StatusRow(ok: diag.accessibilityGranted, text: diag.accessibilityGranted ? "Доступ получен" : "Доступа пока нет")
            if !diag.accessibilityGranted {
                Button("Открыть системные настройки") { Permissions.requestAccessibility() }
            }
            if settings.activation == .forceClickBuiltIn {
                Divider()
                Text("Для встроенного сильного нажатия macOS может дополнительно попросить «Мониторинг ввода».")
                    .fixedSize(horizontal: false, vertical: true)
                StatusRow(ok: diag.forceMonitorRunning, text: diag.forceMonitorRunning ? "Распознаватель сильного нажатия запущен" : "Распознаватель ещё не запущен")
                if !diag.forceMonitorRunning {
                    Button("Открыть «Мониторинг ввода»") { Permissions.openInputMonitoring() }
                }
            }
            Text("Если после выдачи разрешения статус не обновился, перезапустите Force Click Manager из строки меню.")
                .font(.caption).foregroundStyle(.secondary)
        case 2:
            Text("Что показывать после вызова").font(.title3.bold())
            ResultModePicker()
            if settings.resultMode == .card {
                GroupBox("Источник ответа") {
                    VStack(alignment: .leading, spacing: 8) { ProviderSection(compact: true) }
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                Text("Совет: бесплатная нейросеть GLM-4.7-Flash от Z.ai отвечает лучше словаря. Зарегистрируйтесь на z.ai, создайте ключ и вставьте его сюда.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Picker("Язык ответа", selection: $settings.answerLanguage) {
                ForEach(AnswerLanguage.all, id: \.self) { Text($0).tag($0) }
            }
            .frame(maxWidth: 320)
        default:
            Text("Попробуйте на слове в другом приложении").font(.title3.bold())
            Steps(items: [
                "Откройте TextEdit или Safari.",
                "Наведите указатель на любое слово.",
                settings.activation.usesForceClick
                    ? "Сильно нажмите на трекпад — или нажмите \(settings.shortcut.displayString)."
                    : "Нажмите \(settings.shortcut.displayString).",
            ])
            Text("Сейчас включён режим проверки: ничего не отправляется, возле слова появится карточка с тем, что удалось прочитать.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let e = diag.entries.first {
                GroupBox {
                    VStack(alignment: .leading, spacing: 4) {
                        StatusRow(ok: e.success, text: e.success ? "Получилось!" : "Вызов пришёл, но текст не найден")
                        Text(e.summary).font(.callout).fixedSize(horizontal: false, vertical: true)
                        Text("Источник: \(e.source.rawValue)").font(.caption).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Жду вызова…").foregroundStyle(.secondary)
                }
            }
        }
    }

    private func finish() {
        diag.isTesting = false
        settings.onboardingDone = true
        onFinish()
    }
}
