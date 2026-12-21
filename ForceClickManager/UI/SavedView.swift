import SwiftUI
import AppKit

/// Запрос имени папки (новая или переименование).
enum FolderNamePrompt {
    static func ask(title: String, initial: String) -> String? {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = initial
        field.placeholderString = L("Название папки")
        alert.accessoryView = field
        alert.addButton(withTitle: L("Готово"))
        alert.addButton(withTitle: L("Отмена"))
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : String(name.prefix(60))
    }

    static func confirm(_ title: String, _ text: String, action: String) -> Bool {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.alertStyle = .warning
        alert.addButton(withTitle: action)
        alert.addButton(withTitle: L("Отмена"))
        return alert.runModal() == .alertFirstButtonReturn
    }
}

/// Окно «Сохранённое»: папки → слова → слово с ответом и заметкой.
@MainActor
struct SavedView: View {
    @ObservedObject var store = SavedStore.shared
    @ObservedObject var account = CloudAccount.shared

    /// "all" — все слова, "default" — «Сохранённое», иначе id папки.
    @State private var folderSel: String? = "all"
    @State private var wordSel: String?
    @State private var search = ""

    var body: some View {
        Group {
            if account.signedIn {
                NavigationSplitView {
                    sidebar
                } content: {
                    wordList
                } detail: {
                    if let w = store.words.first(where: { $0.id == wordSel }) {
                        SavedWordDetail(word: w).id(w.id)
                    } else {
                        Text(store.words.isEmpty ? L("Пока ничего не сохранено. Нажмите «★ Сохранить» в карточке ответа.") : L("Выберите слово"))
                            .foregroundStyle(.secondary).multilineTextAlignment(.center).padding()
                    }
                }
            } else {
                signInPlaceholder
            }
        }
        .frame(minWidth: 820, minHeight: 500)
        .task { if account.signedIn { await store.load() } }
    }

    // MARK: Папки

    private var sidebar: some View {
        List(selection: $folderSel) {
            Label(LF("Все слова (%@)", store.words.count), systemImage: "tray.full").tag("all")
            Label("\(SavedStore.defaultFolderName) (\(store.count(in: nil)))", systemImage: "star").tag("default")
            if !store.folders.isEmpty {
                Section(L("Папки")) {
                    ForEach(store.folders) { f in
                        Label("\(f.name) (\(store.count(in: f.id)))", systemImage: "folder").tag(f.id)
                            .contextMenu {
                                Button(L("Переименовать…")) { rename(f) }
                                Button(L("Удалить папку…"), role: .destructive) { delete(f) }
                            }
                    }
                }
            }
        }
        .navigationSplitViewColumnWidth(min: 180, ideal: 210)
        .safeAreaInset(edge: .bottom) {
            HStack {
                Button { newFolder() } label: { Label(L("Новая папка"), systemImage: "folder.badge.plus") }
                Spacer()
                Button { Task { await store.load() } } label: { Image(systemName: "arrow.clockwise") }
                    .help(L("Обновить"))
            }
            .buttonStyle(.borderless).padding(8)
        }
    }

    // MARK: Слова

    private var filtered: [SavedWord] {
        let inFolder: [SavedWord]
        switch folderSel {
        case "all", nil: inFolder = store.words
        case "default": inFolder = store.words.filter { $0.folderId == nil }
        case let id?: inFolder = store.words.filter { $0.folderId == id }
        }
        let q = search.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return inFolder }
        return inFolder.filter {
            $0.text.localizedCaseInsensitiveContains(q) || $0.answer.localizedCaseInsensitiveContains(q) || $0.note.localizedCaseInsensitiveContains(q)
        }
    }

    private var wordList: some View {
        List(filtered, selection: $wordSel) { w in
            VStack(alignment: .leading, spacing: 2) {
                Text(w.text).font(.headline).lineLimit(1)
                if !w.answer.isEmpty {
                    Text(w.answer).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            .padding(.vertical, 2)
            .tag(w.id)
        }
        .navigationSplitViewColumnWidth(min: 220, ideal: 260)
        .overlay {
            if store.loading && store.words.isEmpty { ProgressView() }
        }
        .safeAreaInset(edge: .top) {
            VStack(alignment: .leading, spacing: 6) {
                TextField(L("Поиск"), text: $search).textFieldStyle(.roundedBorder)
                if let e = store.errorText {
                    Label(e, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(8)
        }
    }

    private var signInPlaceholder: some View {
        VStack(spacing: 14) {
            Image(systemName: "star.circle").font(.system(size: 44)).foregroundStyle(.secondary)
            Text(L("Войдите, чтобы сохранять слова в закладки.")).font(.title3)
            Text(L("Сохранённые слова хранятся в вашем аккаунте и видны на всех ваших Mac."))
                .foregroundStyle(.secondary)
            HStack {
                ForEach(CloudLoginProvider.allCases) { p in
                    Button(p.buttonTitle) { account.signIn(p) }
                }
            }
        }
        .padding(40)
    }

    // MARK: Действия с папками

    private func newFolder() {
        guard let name = FolderNamePrompt.ask(title: L("Новая папка"), initial: "") else { return }
        Task { if let f = await store.createFolder(name: name) { folderSel = f.id } }
    }

    private func rename(_ f: SavedFolder) {
        guard let name = FolderNamePrompt.ask(title: L("Переименовать папку"), initial: f.name) else { return }
        Task { await store.rename(f, to: name) }
    }

    private func delete(_ f: SavedFolder) {
        guard FolderNamePrompt.confirm(LF("Удалить папку «%@»?", f.name),
                                       LF("Слова из неё перейдут в «%@».", SavedStore.defaultFolderName),
                                       action: L("Удалить")) else { return }
        if folderSel == f.id { folderSel = "all" }
        Task { await store.delete(f) }
    }
}

/// Слово: ответ, предложение, откуда и когда, заметка, перенос в папку, удаление.
@MainActor
struct SavedWordDetail: View {
    let word: SavedWord
    @ObservedObject var store = SavedStore.shared
    @State private var note: String
    @State private var savingNote = false

    init(word: SavedWord) {
        self.word = word
        _note = State(initialValue: word.note)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(word.text).font(.title.bold()).textSelection(.enabled)

                Picker(L("Папка"), selection: Binding(
                    get: { word.folderId ?? "" },
                    set: { new in Task { await store.update(word, folderId: .some(new.isEmpty ? nil : new)) } })) {
                    Text(SavedStore.defaultFolderName).tag("")
                    ForEach(store.folders) { f in Text(f.name).tag(f.id) }
                }
                .frame(maxWidth: 320)

                if !word.answer.isEmpty {
                    Text(word.answer).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
                if !word.sentence.isEmpty {
                    Text("«\(word.sentence)»").italic().foregroundStyle(.secondary)
                        .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
                Text(meta).font(.caption).foregroundStyle(.secondary)

                VStack(alignment: .leading, spacing: 6) {
                    Text(L("Заметка")).font(.headline)
                    TextEditor(text: $note)
                        .font(.body)
                        .frame(minHeight: 90)
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.3)))
                    Button(savingNote ? L("Сохраняю…") : L("Сохранить заметку")) {
                        savingNote = true
                        Task { await store.update(word, note: note); savingNote = false }
                    }
                    .disabled(note == word.note || savingNote)
                }

                HStack {
                    Button(L("Скопировать")) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(word.answer.isEmpty ? word.text : "\(word.text) — \(word.answer)", forType: .string)
                    }
                    Spacer()
                    Button(L("Удалить"), role: .destructive) {
                        if FolderNamePrompt.confirm(LF("Удалить «%@» из сохранённых?", word.text), "", action: L("Удалить")) {
                            Task { await store.delete(word) }
                        }
                    }
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var meta: String {
        let f = DateFormatter()
        f.locale = Loc.locale
        f.dateStyle = .medium
        f.timeStyle = .short
        let date = f.string(from: word.createdAt)
        return word.app.isEmpty ? date : "\(word.app) · \(date)"
    }
}
