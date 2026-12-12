import Foundation

/// Последний релиз на GitHub.
struct ReleaseInfo: Equatable {
    let version: String
    let notes: String
    let pageURL: URL
    let dmgURL: URL?
}

/// Чистая логика автообновления: разбор ответа GitHub, сравнение версий, проверка адресов.
/// Сеть, установка и окна — в App/Updater.swift.
enum UpdateLogic {
    static let latestReleaseAPI = URL(string: "https://api.github.com/repos/DeazOut/ForceClickManager/releases/latest")!
    static let releasesPage = URL(string: "https://github.com/DeazOut/ForceClickManager/releases/latest")!
    /// Имя файла в релизе. На него же ссылается кнопка Download в README.
    static let assetName = "ForceClickManager.dmg"

    /// Разбор https://api.github.com/repos/…/releases/latest. Черновики и предрелизы пропускаем.
    static func parseLatest(_ data: Data) -> ReleaseInfo? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = obj["tag_name"] as? String, !tag.isEmpty,
              (obj["draft"] as? Bool) != true, (obj["prerelease"] as? Bool) != true,
              let page = (obj["html_url"] as? String).flatMap(URL.init(string:)) else { return nil }
        let assets = obj["assets"] as? [[String: Any]] ?? []
        let dmg = assets.first { ($0["name"] as? String) == assetName }
            ?? assets.first { (($0["name"] as? String) ?? "").lowercased().hasSuffix(".dmg") }
        let dmgURL = (dmg?["browser_download_url"] as? String).flatMap(URL.init(string:))
        return ReleaseInfo(version: cleanVersion(tag), notes: obj["body"] as? String ?? "", pageURL: page, dmgURL: dmgURL)
    }

    /// «v1.2.0» → «1.2.0».
    static func cleanVersion(_ v: String) -> String {
        var s = v.trimmingCharacters(in: .whitespaces)
        if s.lowercased().hasPrefix("v") { s.removeFirst() }
        return s
    }

    /// «1.10.2-beta» → [1, 10, 2].
    static func components(_ v: String) -> [Int] {
        cleanVersion(v).split(separator: ".").map { part in Int(part.prefix { $0.isNumber }) ?? 0 }
    }

    static func isNewer(_ remote: String, than local: String) -> Bool {
        let a = components(remote), b = components(local)
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    /// Обновление скачиваем только с GitHub по HTTPS.
    static func isTrustedDownload(_ url: URL) -> Bool {
        guard url.scheme == "https", let host = url.host?.lowercased() else { return false }
        return host == "github.com" || host.hasSuffix(".github.com") || host.hasSuffix(".githubusercontent.com")
    }

    /// Описание релиза без разметки Markdown. В описании английская часть, затем «---» и русская —
    /// показываем ту, что подходит к языку интерфейса.
    static func plainNotes(_ markdown: String, russian: Bool, limit: Int = 600) -> String {
        let parts = markdown.components(separatedBy: "\n---")
        var text = (russian && parts.count > 1 ? parts[1] : parts[0])
        for token in ["**", "__", "`", "### ", "## ", "# "] { text = text.replacingOccurrences(of: token, with: "") }
        text = text.replacingOccurrences(of: "\\[([^\\]]+)\\]\\([^)]+\\)", with: "$1", options: .regularExpression)
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.count > limit {
            text = String(text.prefix(limit)).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
        }
        return text
    }
}
