import AppKit
import SwiftUI

/// Suche im geöffneten Ordner nach Dateiname, Ort und dem, was auf den Fotos zu sehen ist. Fragt nie im Internet nach,
/// sondern nutzt nur Orte, die die App schon einmal ermittelt hat. Die Inhalte erkennt `PhotoSense` auf diesem Mac.
@MainActor final class PhotoSearch: ObservableObject {
    @Published var text = "" { didSet { if text != oldValue { refresh(); if active { learnPlaces() } } } }
    /// Passende Fotos; nil, solange nicht gesucht wird.
    @Published private(set) var hits: Set<URL>?
    /// Setzt den Cursor in das Suchfeld, sobald es zu sehen ist.
    @Published var wantsFocus = false
    private var files = [URL](), places = [URL: String](), shown = [URL: String](), contents = [URL: Set<String>]()
    private var worker: Task<Void, Never>?
    private let book: PlaceBook
    init(book: PlaceBook = .shared) { self.book = book }

    private var words: [String] { text.split(whereSeparator: \.isWhitespace).map(String.init) }
    var active: Bool { !words.isEmpty }
    /// Jedes eingegebene Wort muss vorkommen, Groß- und Kleinschreibung und Akzente sind egal.
    func matches(_ value: String) -> Bool { let words = words; return !words.isEmpty && words.allSatisfy { value.localizedStandardContains($0) } }
    func filter(_ photos: [URL]) -> [URL] { hits.map { hits in photos.filter { hits.contains($0) } } ?? photos }

    func use(_ next: [URL]) {
        guard next != files else { return }
        files = next; places = [:]; shown = [:]; worker?.cancel(); worker = nil
        refresh(); if active { learnPlaces() }
    }
    /// Liest die Orte neu, nachdem einer festgelegt wurde.
    func renew() {
        places = [:]; shown = [:]; worker?.cancel(); worker = nil
        refresh(); if active { learnPlaces() }
    }
    /// Orte, die gerade auf den Fotos stehen.
    func see(_ names: [URL: String]) {
        guard names != shown, !names.isEmpty else { return }
        shown.merge(names) { _, new in new }
        if active { refresh() }
    }
    /// Was auf den Fotos zu sehen ist, soweit schon erkannt.
    func know(_ looks: [URL: PhotoLook]) {
        contents = looks.mapValues { Set($0.labels) }
        if active { refresh() }
    }
    private func refresh() {
        guard active else { if hits != nil { hits = nil }; return }
        // Jedes Wort darf woanders stehen: „Strand Norwegen“ findet Strandfotos aus Norwegen.
        let words = words.map { ($0, PhotoWords.labels($0)) }
        let next = Set(files.filter { url in
            let text = [url.lastPathComponent, places[url], shown[url]].compactMap { $0 }.joined(separator: "\n"), seen = contents[url] ?? []
            return words.allSatisfy { word, labels in text.localizedStandardContains(word) || !seen.isDisjoint(with: labels) }
        })
        if next != hits { hits = next }
    }
    /// Liest einmal je Ordner die Aufnahmeorte aus den Dateien und schlägt sie im Gedächtnis der App nach.
    private func learnPlaces() {
        guard worker == nil, !files.isEmpty else { return }
        let all = files, book = book
        worker = Task {
            for start in stride(from: 0, to: all.count, by: 60) {
                let part = Array(all[start..<min(all.count, start + 60)])
                let (spots, own) = await Task.detached(priority: .utility) {
                    // Fotos, die nur in der Cloud liegen, müssten sonst alle geladen werden.
                    (photoCoordinates(part.filter { !Loading.isRemote($0) }), Dictionary(uniqueKeysWithValues: part.compactMap { u in PhotoNotes.shared[u]?.place.map { (u, $0) } }))
                }.value
                let names = await book.recall(spots).merging(own) { _, new in new }.mapValues { $0.name + " " + $0.country }
                if Task.isCancelled { return }
                if !names.isEmpty { places.merge(names) { _, new in new }; refresh() }
            }
        }
    }
}

/// Das Suchfeld von macOS für die Symbolleiste.
struct SearchField: NSViewRepresentable {
    @ObservedObject var search: PhotoSearch
    /// Eingabetaste oder Esc im leeren Feld: zurück zu den Fotos.
    let leave: () -> Void
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.placeholderString = "Suchen"; field.sendsSearchStringImmediately = true; field.delegate = context.coordinator
        field.setAccessibilityLabel("Fotos suchen"); field.toolTip = "Nach Dateiname, Ort oder Inhalt suchen, zum Beispiel „Strand“ · ⌘F"
        return field
    }
    func updateNSView(_ field: NSSearchField, context: Context) {
        context.coordinator.search = search; context.coordinator.leave = leave
        if field.stringValue != search.text { field.stringValue = search.text }
        if search.wantsFocus { DispatchQueue.main.async { if search.wantsFocus { search.wantsFocus = false; field.window?.makeFirstResponder(field) } } }
    }
    @MainActor final class Coordinator: NSObject, NSSearchFieldDelegate {
        var search: PhotoSearch?, leave: () -> Void = {}
        func controlTextDidChange(_ note: Notification) { if let field = note.object as? NSSearchField { search?.text = field.stringValue } }
        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.insertNewline(_:)): leave(); return true
            case #selector(NSResponder.cancelOperation(_:)):
                if control.stringValue.isEmpty { leave() } else { control.stringValue = ""; search?.text = "" }
                return true
            default: return false
            }
        }
    }
}

/// Ordner und Fotobücher, deren Name zur Suche passt.
struct SearchPlaces: View {
    let folders: [(path: String, name: String)], books: [BookShelf.Info]
    let openFolder: (String) -> Void, openBook: (UUID) -> Void
    var body: some View {
        if !folders.isEmpty || !books.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Text("Auch gefunden:").foregroundStyle(.secondary)
                    ForEach(folders, id: \.path) { folder in Button { openFolder(folder.path) } label: { Label(folder.name, systemImage: "folder") }.help(folder.path) }
                    ForEach(books) { book in Button { openBook(book.id) } label: { Label(book.name, systemImage: "book.closed") }.help("Fotobuch öffnen") }
                }.font(.callout).controlSize(.small).padding(.horizontal, 16).padding(.vertical, 8)
            }
        }
    }
}
