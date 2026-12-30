import SwiftUI

// Projekte: Fotoordner, Touren und Fotobücher einer Reise an einer Stelle.
// Gespeichert ist nur die Zuordnung. Fotos, Karten und Bücher bleiben, wo sie sind.

/// Was zu einem Projekt gehören kann.
enum ProjectItem: Hashable { case folder(String), tour(UUID), book(UUID) }

struct Project: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    var created = Date()
    var folders = [String](), tours = [UUID](), books = [UUID]()
    func holds(_ item: ProjectItem) -> Bool {
        switch item { case .folder(let path): return folders.contains(path); case .tour(let id): return tours.contains(id); case .book(let id): return books.contains(id) }
    }
    mutating func drop(_ item: ProjectItem) {
        switch item { case .folder(let path): folders.removeAll { $0 == path }; case .tour(let id): tours.removeAll { $0 == id }; case .book(let id): books.removeAll { $0 == id } }
    }
    mutating func take(_ item: ProjectItem) {
        guard !holds(item) else { return }
        switch item { case .folder(let path): folders.append(path); case .tour(let id): tours.append(id); case .book(let id): books.append(id) }
    }
}

/// Ein aufklappbarer Eintrag der Seitenleiste.
enum ProjectGroup: Hashable {
    case loose, project(UUID)
    /// Leer heißt: nichts ist aufgeklappt.
    init?(key: String) { if key == "ohne" { self = .loose } else if let id = UUID(uuidString: key) { self = .project(id) } else { return nil } }
    var key: String { switch self { case .loose: return "ohne"; case .project(let id): return id.uuidString } }
    var project: UUID? { if case .project(let id) = self { return id }; return nil }
}

@MainActor final class Projects: ObservableObject {
    static let shared = Projects()
    @Published private(set) var all = [Project]()
    @Published var error: String?
    private let file: URL
    /// Eine unlesbare Datei wird nie überschrieben.
    private var locked = false

    init(root: URL? = nil) {
        file = (root ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "io.github.stefcollabcode.bildauswahl")).appendingPathComponent("Projekte.json")
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        do { all = try JSONDecoder().decode([Project].self, from: Data(contentsOf: file)) }
        catch { locked = true; self.error = "Die Projekte sind nicht lesbar. Alle Fotos, Karten und Fotobücher stehen deshalb unter „Ohne Projekt“. Die Datei bleibt unverändert erhalten." }
    }
    /// Übernimmt eine Änderung nur, wenn sie sich auch speichern ließ.
    @discardableResult private func change(_ edit: (inout [Project]) -> Void) -> Bool {
        var next = all; edit(&next)
        guard next != all else { return true }
        guard !locked else { error = "Die Projekte sind nicht lesbar und lassen sich deshalb nicht ändern. Die Datei bleibt unverändert erhalten."; return false }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(next).write(to: file, options: .atomic)
            all = next; return true
        } catch { self.error = "Die Projekte konnten nicht gespeichert werden.\n\n" + error.localizedDescription; return false }
    }
    subscript(id: UUID) -> Project? { all.first { $0.id == id } }
    func create(_ name: String) -> UUID? { let project = Project(name: name); return change { $0.append(project) } ? project.id : nil }
    func rename(_ id: UUID, _ name: String) { change { list in if let i = list.firstIndex(where: { $0.id == id }) { list[i].name = name } } }
    /// Löst nur das Projekt auf. Sein Inhalt steht danach unter „Ohne Projekt“.
    func remove(_ id: UUID) { change { $0.removeAll { $0.id == id } } }
    /// Alles gehört höchstens zu einem Projekt. nil heißt „Ohne Projekt“.
    func assign(_ item: ProjectItem, to id: UUID?) {
        change { list in for i in list.indices { if list[i].id == id { list[i].take(item) } else { list[i].drop(item) } } }
    }
    func group(of item: ProjectItem) -> ProjectGroup { all.first { $0.holds(item) }.map { .project($0.id) } ?? .loose }
    /// Nach dem Umbenennen oder Verschieben eines Fotoordners.
    func relocate(_ old: String, _ new: String) {
        change { list in for i in list.indices { list[i].folders = list[i].folders.map { FolderRename.moved($0, old, new) ?? $0 } } }
    }
}

/// Was beim Löschen eines Projekts verschwindet, für die Nachfrage davor.
struct ProjectFarewell: Identifiable {
    let id: UUID, name: String
    var books = [String](), tours = [String](), folders = [String]()
    /// Fotobücher außerhalb des Projekts, die Karten aus seinen Touren zeigen.
    var touched = [String]()
    static func list(_ names: [String]) -> String {
        let all = names.count > 5 ? names.prefix(4).map { "„\($0)“" } + ["\(names.count - 4) weitere"] : names.map { "„\($0)“" }
        return all.count < 2 ? all.joined() : all.dropLast().joined(separator: ", ") + " und " + all.last!
    }
    var text: String {
        var parts = [String]()
        if !books.isEmpty { parts.append((books.count == 1 ? "Das Fotobuch " : "Die Fotobücher ") + Self.list(books) + (books.count == 1 ? " wird" : " werden") + " mit der ganzen Gestaltung gelöscht.") }
        if !tours.isEmpty { parts.append((tours.count == 1 ? "Die Tour " : "Die Touren ") + Self.list(tours) + (tours.count == 1 ? " wird" : " werden") + " mit allen Karten gelöscht.") }
        if !touched.isEmpty { parts.append("Achtung: \(Self.list(touched)) außerhalb dieses Projekts \(touched.count == 1 ? "zeigt" : "zeigen") Karten daraus. Diese Seiten bleiben dann leer.") }
        if !folders.isEmpty { parts.append((folders.count == 1 ? "Der Fotoordner " : "Die Fotoordner ") + Self.list(folders) + (folders.count == 1 ? " verschwindet" : " verschwinden") + " nur aus der App. Ordner und Fotos bleiben im Finder erhalten.") }
        if books.isEmpty, tours.isEmpty { if folders.isEmpty { parts.append("Das Projekt ist leer.") } } else { parts.append("Das lässt sich in der App nicht rückgängig machen.") }
        return parts.joined(separator: "\n\n")
    }
}

// MARK: Fenster

struct NewProjectPanel: View {
    let create: (String) -> Void, close: () -> Void
    @State private var name = ""
    var body: some View {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        VStack(alignment: .leading, spacing: 14) {
            Label("Neues Projekt", systemImage: "suitcase").font(.title2.bold())
            TextField("Name, zum Beispiel „Norwegen 2026“", text: $name).textFieldStyle(.roundedBorder)
            Text("Ein Projekt fasst Fotos, Karten und Fotobücher einer Reise zusammen. Über „Hinzufügen …“ kommt etwas Neues hinein, über „Projekten zuordnen …“ etwas Vorhandenes.").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Abbrechen", action: close).keyboardShortcut(.cancelAction)
                Button("Anlegen") { create(title) }.keyboardShortcut(.defaultAction).disabled(title.isEmpty)
            }
        }.padding(24).frame(width: 420)
    }
}

/// Ordnet Vorhandenes den Projekten zu. Jede Wahl gilt sofort.
struct ProjectSortPanel: View {
    struct Row: Identifiable { let item: ProjectItem, name: String, help: String; var id: ProjectItem { item } }
    @ObservedObject var projects: Projects
    let folders: [Row], tours: [Row], books: [Row]
    let close: () -> Void
    @State private var name = ""
    private var title: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Projekten zuordnen", systemImage: "suitcase").font(.title2.bold())
            Text(projects.all.isEmpty ? "Lege zuerst ein Projekt an, zum Beispiel für eine Reise." : "Wähle rechts, wozu etwas gehört. Deine Dateien bleiben, wo sie sind.").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ViewThatFits(in: .vertical) { rows; ScrollView { rows.padding(.trailing, 14) } }.frame(maxHeight: 380)
            Divider()
            HStack {
                TextField("Neues Projekt, zum Beispiel „Norwegen 2026“", text: $name).textFieldStyle(.roundedBorder).onSubmit(add)
                Button("Anlegen", action: add).disabled(title.isEmpty)
            }
            HStack { Spacer(); Button("Fertig", action: close).keyboardShortcut(.cancelAction) }
        }.padding(24).frame(width: 520)
    }
    private func add() { if !title.isEmpty, projects.create(title) != nil { name = "" } }
    private var rows: some View {
        VStack(alignment: .leading, spacing: 8) { part("Fotos", "folder", folders); part("Karten", "map", tours); part("Fotobücher", "book.closed", books) }
    }
    @ViewBuilder private func part(_ title: String, _ icon: String, _ rows: [Row]) -> some View {
        if !rows.isEmpty {
            PanelPart(title)
            ForEach(rows) { row in
                HStack {
                    Label(row.name, systemImage: icon).lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading).help(row.help)
                    Picker(row.name, selection: Binding(get: { projects.group(of: row.item).project }, set: { projects.assign(row.item, to: $0) })) {
                        Text("Ohne Projekt").tag(UUID?.none)
                        ForEach(projects.all) { Text($0.name).tag(UUID?.some($0.id)) }
                    }.labelsHidden().frame(width: 200, alignment: .trailing).disabled(projects.all.isEmpty)
                }
            }
        }
    }
}
