import AppKit

/// Пункт «Спросить Force Click Manager» в контекстном меню выделенного текста (меню «Службы» macOS).
/// Приложение получает выделенный текст через буфер служб и показывает по нему карточку у указателя.
/// Имя метода совпадает с NSMessage в Info.plist.
final class ServiceProvider: NSObject {
    var onText: ((String, AppInfo?) -> Void)?

    @objc func askAboutSelection(_ pboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        let text = ServiceText.clean(pboard.string(forType: .string))
        guard let text else { return }
        let app = NSWorkspace.shared.frontmostApplication.map { AppInfo(pid: $0.processIdentifier) }
        DispatchQueue.main.async { [weak self] in self?.onText?(text, app) }
    }
}

enum ServiceText {
    /// Обрезает пробелы и ограничивает длину; пустое выделение — nil.
    static func clean(_ s: String?) -> String? {
        guard var t = s?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        if t.count > PromptBuilder.maxTextLength { t = String(t.prefix(PromptBuilder.maxTextLength)) }
        return t
    }
}
