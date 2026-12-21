import Foundation

struct SavedFolder: Identifiable, Equatable, Hashable {
    let id: String
    var name: String
}

struct SavedWord: Identifiable, Equatable {
    let id: String
    var folderId: String?
    let text: String
    let answer: String
    let sentence: String
    let app: String
    var note: String
    let createdAt: Date
}

/// Сохранённые слова вошедшего пользователя (закладки): хранятся в аккаунте Force Click Cloud.
/// folderId == nil — папка «Сохранённое».
@MainActor
final class SavedStore: ObservableObject {
    static let shared = SavedStore()

    @Published private(set) var folders: [SavedFolder] = []
    @Published private(set) var words: [SavedWord] = []
    @Published private(set) var loading = false
    @Published private(set) var loaded = false
    @Published var errorText: String?

    nonisolated static var defaultFolderName: String { L("Сохранённое") }

    func count(in folderId: String?) -> Int { words.filter { $0.folderId == folderId }.count }

    func folderName(_ id: String?) -> String {
        guard let id else { return Self.defaultFolderName }
        return folders.first { $0.id == id }?.name ?? Self.defaultFolderName
    }

    func reset() {
        folders = []
        words = []
        loaded = false
        errorText = nil
    }

    // MARK: Сервер

    func load() async {
        guard CloudSession.token != nil else { reset(); return }
        loading = true
        defer { loading = false }
        guard let obj = await call("/v1/saved", method: "GET", json: nil) else { return }
        folders = (obj["folders"] as? [[String: Any]] ?? []).compactMap(Self.folder)
        words = (obj["words"] as? [[String: Any]] ?? []).compactMap(Self.word)
        loaded = true
    }

    /// Сохраняет слово; то же слово в той же папке не дублируется (сервер вернёт существующее).
    @discardableResult
    func save(text: String, answer: String?, sentence: String?, app: String?, folderId: String?) async -> SavedWord? {
        var body: [String: Any] = ["text": text]
        if let answer { body["answer"] = answer }
        if let sentence { body["sentence"] = sentence }
        if let app { body["app"] = app }
        if let folderId { body["folderId"] = folderId }
        guard let obj = await call("/v1/saved", method: "POST", json: body),
              let w = (obj["word"] as? [String: Any]).flatMap(Self.word) else { return nil }
        words.removeAll { $0.id == w.id }
        words.insert(w, at: 0)
        return w
    }

    @discardableResult
    func update(_ word: SavedWord, note: String? = nil, folderId: String?? = nil) async -> Bool {
        var body: [String: Any] = [:]
        if let note { body["note"] = note }
        if let folderId { body["folderId"] = folderId.map { $0 as Any } ?? NSNull() }
        guard let obj = await call("/v1/saved/\(word.id)", method: "PATCH", json: body),
              let w = (obj["word"] as? [String: Any]).flatMap(Self.word) else { return false }
        if let i = words.firstIndex(where: { $0.id == w.id }) { words[i] = w }
        return true
    }

    func delete(_ word: SavedWord) async {
        guard await call("/v1/saved/\(word.id)", method: "DELETE", json: nil) != nil else { return }
        words.removeAll { $0.id == word.id }
    }

    func createFolder(name: String) async -> SavedFolder? {
        guard let obj = await call("/v1/folders", method: "POST", json: ["name": name]),
              let f = (obj["folder"] as? [String: Any]).flatMap(Self.folder) else { return nil }
        folders.append(f)
        return f
    }

    func rename(_ folder: SavedFolder, to name: String) async {
        guard let obj = await call("/v1/folders/\(folder.id)", method: "PATCH", json: ["name": name]),
              let f = (obj["folder"] as? [String: Any]).flatMap(Self.folder),
              let i = folders.firstIndex(where: { $0.id == f.id }) else { return }
        folders[i] = f
    }

    /// Слова из удалённой папки переходят в «Сохранённое».
    func delete(_ folder: SavedFolder) async {
        guard await call("/v1/folders/\(folder.id)", method: "DELETE", json: nil) != nil else { return }
        folders.removeAll { $0.id == folder.id }
        for i in words.indices where words[i].folderId == folder.id { words[i].folderId = nil }
    }

    // MARK: Помощники

    private func call(_ path: String, method: String, json: [String: Any]?) async -> [String: Any]? {
        do {
            let req = try CloudAPI.request(path, method: method, json: json, timeout: 12)
            let (status, obj) = try await CloudAPI.send(req)
            switch status {
            case 200:
                errorText = nil
                return obj
            case 401:
                errorText = L("Войдите в аккаунт, чтобы сохранять слова.")
            case 409:
                errorText = (obj["error"] as? String) == "too_many_folders"
                    ? L("Достигнут предел числа папок.")
                    : L("Достигнут предел числа сохранённых слов.")
            default:
                errorText = L("Не удалось выполнить действие с сохранёнными словами. Попробуйте ещё раз.")
            }
        } catch {
            errorText = (error as? AnswerError)?.errorDescription ?? CloudAPI.unreachableText
        }
        return nil
    }

    nonisolated static func folder(_ o: [String: Any]) -> SavedFolder? {
        guard let id = o["id"] as? String, let name = o["name"] as? String else { return nil }
        return SavedFolder(id: id, name: name)
    }

    nonisolated static func word(_ o: [String: Any]) -> SavedWord? {
        guard let id = o["id"] as? String, let text = o["text"] as? String else { return nil }
        let date = (o["createdAt"] as? String).flatMap { ISO8601DateFormatter.withFractions.date(from: $0) ?? ISO8601DateFormatter().date(from: $0) } ?? Date()
        return SavedWord(id: id, folderId: o["folderId"] as? String, text: text,
                         answer: o["answer"] as? String ?? "", sentence: o["sentence"] as? String ?? "",
                         app: o["app"] as? String ?? "", note: o["note"] as? String ?? "", createdAt: date)
    }
}
