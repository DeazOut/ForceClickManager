import SwiftUI
import AppKit

// MARK: - Проверить жест

@MainActor
struct TestPanel: View {
    @ObservedObject var diag = DiagnosticsLog.shared
    @ObservedObject var settings = AppSettings.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("Проверка вызова")).font(.title2.bold())
            Text(L("Пока это окно открыто, вызовы только записываются — ничего не отправляется и не открывается."))
                .foregroundStyle(.secondary)
            Steps(items: [
                L("Откройте TextEdit или Safari (не это окно)."),
                L("Наведите указатель на слово."),
                settings.activation.usesForceClick
                    ? LF("Сильно нажмите на трекпад до второго щелчка — или нажмите %@.", settings.shortcut.displayString)
                    : LF("Нажмите %@.", settings.shortcut.displayString),
            ])
            GroupBox {
                VStack(alignment: .leading, spacing: 6) {
                    StatusRow(ok: diag.accessibilityGranted, text: diag.accessibilityGranted ? L("Доступ «Универсальный доступ» есть") : L("Нет доступа «Универсальный доступ» — слово не прочитать"))
                    StatusRow(ok: !HotkeyManager.shared.lastRegistrationFailed, text: LF("Сочетание %@ %@", settings.shortcut.displayString, HotkeyManager.shared.lastRegistrationFailed ? L("занято другой программой") : L("зарегистрировано")))
                    switch settings.activation {
                    case .forceClickBuiltIn:
                        StatusRow(ok: diag.forceMonitorRunning, text: diag.forceMonitorRunning ? L("Встроенный распознаватель запущен") : L("Встроенный распознаватель не запущен"))
                        StatusRow(ok: diag.pressureEvents > 0, text: LF("События давления из других окон: %@ (последняя стадия: %@)", diag.pressureEvents, diag.lastStage))
                        Text(L("Если при сильном нажатии в другом окне счётчик не растёт, macOS не отдаёт этот жест на вашем Mac — выберите BetterTouchTool или сочетание клавиш."))
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    case .forceClickBTT:
                        Text(LF("BetterTouchTool должен отправлять %@. Вызов появится ниже с источником «сочетание клавиш».", settings.shortcut.displayString))
                            .font(.caption).foregroundStyle(.secondary)
                    case .hotkeyOnly:
                        EmptyView()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Text(L("Журнал вызовов")).font(.headline)
                Spacer()
                Button(L("Очистить")) { diag.clear() }
            }
            List(diag.entries) { e in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Image(systemName: e.success ? "checkmark.circle.fill" : "questionmark.circle")
                            .foregroundStyle(e.success ? Color.green : Color.orange)
                        Text(e.date.formatted(date: .omitted, time: .standard)).monospacedDigit()
                        Text(e.source.title).foregroundStyle(.secondary)
                    }
                    Text(e.summary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(minHeight: 160)
            Text(L("Записи нет — не срабатывает жест или сочетание. Запись есть, но «Текст не найден» — приложение не отдаёт текст: выделите его и повторите."))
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

    private let titles = [L("Как вызывать"), L("Разрешение"), L("Что показывать"), L("Проверка")]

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
                if step > 0 { Button(L("Назад")) { step -= 1 } }
                Spacer()
                if step < titles.count - 1 {
                    Button(L("Далее")) { step += 1 }.keyboardShortcut(.defaultAction)
                } else {
                    Button(L("Готово")) { finish() }.keyboardShortcut(.defaultAction)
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
            Text(L("Force Click Manager объясняет или переводит слово под указателем.")).font(.title3.bold())
            LanguagePicker().frame(maxWidth: 360)
            ActivationPicker()
            HStack {
                Text(L("Сочетание клавиш:"))
                ShortcutRecorder(shortcut: $settings.shortcut).frame(width: 240)
            }
            if settings.activation == .forceClickBTT {
                GroupBox("BetterTouchTool") { BTTInstructions().frame(maxWidth: .infinity, alignment: .leading) }
            }
            if settings.activation == .forceClickBuiltIn {
                Toggle(L("Не открывать системный словарь при сильном нажатии"), isOn: $settings.suppressLookUp)
            }
            if settings.activation == .forceClickBTT || (settings.activation == .forceClickBuiltIn && !settings.suppressLookUp) {
                GroupBox(L("Системный словарь на трекпаде")) { LookUpInstructions().frame(maxWidth: .infinity, alignment: .leading) }
            }
        case 1:
            Text(L("Разрешите читать текст под указателем")).font(.title3.bold())
            Text(L("macOS попросит включить Force Click Manager в «Конфиденциальность и безопасность → Универсальный доступ». Это нужно, чтобы узнать слово под указателем через Accessibility API. Приложение читает только небольшой фрагмент в точке вызова, не делает снимков экрана и не трогает буфер обмена."))
                .fixedSize(horizontal: false, vertical: true)
            StatusRow(ok: diag.accessibilityGranted, text: diag.accessibilityGranted ? L("Доступ получен") : L("Доступа пока нет"))
            if !diag.accessibilityGranted {
                Button(L("Открыть системные настройки")) { Permissions.requestAccessibility() }
            }
            if settings.activation == .forceClickBuiltIn {
                Divider()
                Text(L("Для встроенного сильного нажатия macOS может дополнительно попросить «Мониторинг ввода»."))
                    .fixedSize(horizontal: false, vertical: true)
                StatusRow(ok: diag.forceMonitorRunning, text: diag.forceMonitorRunning ? L("Распознаватель сильного нажатия запущен") : L("Распознаватель ещё не запущен"))
                if !diag.forceMonitorRunning {
                    Button(L("Открыть «Мониторинг ввода»")) { Permissions.openInputMonitoring() }
                }
            }
            Text(L("Если после выдачи разрешения статус не обновился, перезапустите Force Click Manager из строки меню."))
                .font(.caption).foregroundStyle(.secondary)
        case 2:
            Text(L("Что показывать после вызова")).font(.title3.bold())
            ResultModePicker()
            if settings.resultMode == .card {
                GroupBox(L("Источник ответа")) {
                    VStack(alignment: .leading, spacing: 8) { ProviderSection(compact: true) }
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if settings.provider == .dictionary {
                    Text(L("Совет: «Force Click Cloud» отвечает на любые слова и фразы на любом языке — бесплатно и без настройки."))
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Picker(L("Язык ответа"), selection: $settings.answerLanguage) {
                ForEach(AnswerLanguage.options(including: settings.answerLanguage), id: \.self) { Text(AnswerLanguage.title($0)).tag($0) }
            }
            .frame(maxWidth: 320)
        default:
            Text(L("Попробуйте на слове в другом приложении")).font(.title3.bold())
            Steps(items: [
                L("Откройте TextEdit или Safari."),
                L("Наведите указатель на любое слово."),
                settings.activation.usesForceClick
                    ? LF("Сильно нажмите на трекпад — или нажмите %@.", settings.shortcut.displayString)
                    : LF("Нажмите %@.", settings.shortcut.displayString),
            ])
            Text(L("Сейчас включён режим проверки: ничего не отправляется, возле слова появится карточка с тем, что удалось прочитать."))
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let e = diag.entries.first {
                GroupBox {
                    VStack(alignment: .leading, spacing: 4) {
                        StatusRow(ok: e.success, text: e.success ? L("Получилось!") : L("Вызов пришёл, но текст не найден"))
                        Text(e.summary).font(.callout).fixedSize(horizontal: false, vertical: true)
                        Text(LF("Источник: %@", e.source.title)).font(.caption).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(L("Жду вызова…")).foregroundStyle(.secondary)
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
