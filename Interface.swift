import AppKit
import ImageIO
import SwiftUI

// Bausteine der Mac-Oberfläche: Bereiche der Seitenleiste, gemerkte Ordner,
// Bildinformationen und die Menüleiste.

enum PhotoSection: String, CaseIterable, Identifiable {
    case all, picks, rejected
    var id: Self { self }
    var title: String {
        switch self { case .all: return "Alle Fotos"; case .picks: return "Ausgewählt"; case .rejected: return "Aussortiert" }
    }
    var icon: String {
        switch self { case .all: return "photo.on.rectangle"; case .picks: return "checkmark.circle"; case .rejected: return "eye.slash" }
    }
}

/// Was in der Seitenleiste markiert sein kann.
enum SidebarItem: Hashable { case shelf, section(PhotoSection), book(UUID), tour(UUID) }

/// Die gesammelten Fotoordner für die Seitenleiste.
@MainActor final class Sources: ObservableObject {
    private static let key = "recentFolders"
    private static let nameKey = "folderNames"
    /// Eigene Namen gelten nur in der App. Der Ordner auf der Festplatte heißt weiter wie bisher, damit nichts seinen Platz verliert.
    @Published private var names = UserDefaults.standard.dictionary(forKey: Sources.nameKey) as? [String: String] ?? [:]
    @Published private(set) var paths = UserDefaults.standard.stringArray(forKey: Sources.key) ?? []

    func add(_ url: URL) {
        let path = url.standardizedFileURL.path
        guard !paths.contains(path) else { return }
        paths.append(path)
        UserDefaults.standard.set(paths, forKey: Self.key)
    }
    func name(_ path: String) -> String { names[path] ?? URL(fileURLWithPath: path).lastPathComponent }
    /// Ein leerer Name stellt den Ordnernamen wieder her.
    func rename(_ path: String, _ name: String) {
        names[path] = name.isEmpty || name == URL(fileURLWithPath: path).lastPathComponent ? nil : name
        UserDefaults.standard.set(names, forKey: Self.nameKey)
    }
    /// Nach dem Umbenennen im Finder heißen Ordner und Eintrag gleich.
    func relocate(_ old: String, _ new: String) {
        rename(old, "")
        for (path, name) in names { if let next = FolderRename.moved(path, old, new) { names[path] = nil; names[next] = name } }
        UserDefaults.standard.set(names, forKey: Self.nameKey)
        paths = paths.map { FolderRename.moved($0, old, new) ?? $0 }
        UserDefaults.standard.set(paths, forKey: Self.key)
    }
    func remove(_ path: String) {
        rename(path, "")
        paths.removeAll { $0 == path }
        UserDefaults.standard.set(paths, forKey: Self.key)
    }
}

struct PhotoFacts: Sendable {
    var rows = [(String, String)]()

    static func read(_ url: URL) -> PhotoFacts {
        var facts = PhotoFacts()
        if let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
           let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] {
            let tiff = info[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
            if let date = PhotoNotes.shared[url]?.date ?? captureDate(info) { facts.rows.append(("Aufnahme", date.formatted(date: .abbreviated, time: .shortened))) }
            if let place = PhotoNotes.shared[url]?.place { facts.rows.append(("Ort", place.text(country: true))) }
            if let camera = tiff?[kCGImagePropertyTIFFModel] as? String { facts.rows.append(("Kamera", camera)) }
            if let w = info[kCGImagePropertyPixelWidth] as? Int, let h = info[kCGImagePropertyPixelHeight] as? Int {
                // Orientierung 5 bis 8: Das Bild ist gedreht gespeichert.
                let turned = (info[kCGImagePropertyOrientation] as? Int ?? 1) >= 5
                facts.rows.append(("Maße", turned ? "\(h) × \(w)" : "\(w) × \(h)"))
            }
        }
        if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize {
            facts.rows.append(("Größe", Int64(size).formatted(.byteCount(style: .file))))
        }
        return facts
    }
}

struct PhotoFactsView: View {
    let url: URL
    @State private var facts = PhotoFacts()
    @ObservedObject private var places = PlaceNames.shared
    var body: some View {
        VStack(spacing: 6) {
            ForEach(facts.rows, id: \.0) { row in
                HStack(alignment: .firstTextBaseline) {
                    Text(row.0).foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    Text(row.1).multilineTextAlignment(.trailing).textSelection(.enabled)
                }
            }
        }.font(.callout).task(id: "\(places.round)|\(url.path)") {
            let url = url
            let value = await Loading.run(url) { PhotoFacts.read(url) }
            if !Task.isCancelled, let value { facts = value }
        }
    }
}

// MARK: Menüleiste

/// Verbindet die Menüleiste mit dem Fenster. Verglichen wird nur, was die Menüs anzeigen.
struct WindowActions: Equatable {
    let enabled: Set<SheetCommand>
    /// Anzahl der ausgewählten Fotos und der Fotos, die „Rückgängig“ zurücksetzt, für die Titel im Menü.
    var picks = 0, pasted = 0
    let run: (SheetCommand) -> Void
    let search: () -> Void
    /// Cursor in das Suchfeld für Fotos setzen.
    let find: () -> Void
    /// Kurze Anleitung zum Fotobuch.
    var tips: () -> Void = {}
    static func == (a: Self, b: Self) -> Bool { a.enabled == b.enabled && a.picks == b.picks && a.pasted == b.pasted }
}
private struct WindowActionsKey: FocusedValueKey { typealias Value = WindowActions }
extension FocusedValues {
    var windowActions: WindowActions? {
        get { self[WindowActionsKey.self] }
        set { self[WindowActionsKey.self] = newValue }
    }
}

struct AppMenus: Commands {
    @FocusedValue(\.windowActions) private var actions
    static func pasteAll(_ n: Int) -> String { n > 1 ? "Änderungen in alle \(n) ausgewählten Fotos einsetzen …" : SheetCommand.pasteAll.title }
    static func pasteUndo(_ n: Int) -> String { n > 0 ? "Einsetzen in \(n == 1 ? "1 Foto" : "\(n) Fotos") rückgängig machen  (⌘Z)" : SheetCommand.pasteUndo.title }

    /// Einzelne Buchstaben stehen nur im Titel. Als echte Menükürzel würden sie das Tippen in Textfeldern stören.
    private func item(_ cmd: SheetCommand, plain: Bool = false) -> some View {
        Button(plain ? cmd.title : "\(cmd.title)  (\(cmd.key))") { actions?.run(cmd) }
            .disabled(actions?.enabled.contains(cmd) != true)
    }
    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            item(.folder, plain: true).keyboardShortcut("o")
            item(.photosApp, plain: true).keyboardShortcut("o", modifiers: [.command, .shift])
            Divider()
            item(.export, plain: true).keyboardShortcut("e")
            item(.finder)
        }
        CommandGroup(after: .pasteboard) {
            Divider()
            Button("Fotos suchen") { actions?.find() }.keyboardShortcut("f").disabled(actions == nil)
        }
        CommandGroup(before: .sidebar) {
            item(.allPhotos); item(.pickedPhotos); item(.rejectedPhotos)
            Divider()
            item(.preview); item(.enlarge); item(.reduce)
            Divider()
            item(.places); item(.golden); item(.diagonal); item(.invert)
            Divider()
            item(.name); item(.dateOrder); item(.rank)
            Divider()
            item(.info)
        }
        SidebarCommands()
        CommandMenu("Foto") {
            item(.pickNext); item(.pick); item(.best)
            Divider()
            // ⌘A gehört schon zu „Bearbeiten > Alles auswählen“ und wirkt dort auch auf Bilder.
            item(.pickAll); item(.pickDates); item(.series)
            item(.pickNone, plain: true).keyboardShortcut("a", modifiers: [.command, .shift])
            item(.pickUndo, plain: true).keyboardShortcut("a", modifiers: [.command, .option])
            Divider()
            item(.discard); item(.restore)
            Divider()
            item(.edit)
            item(.copyEdits, plain: true).keyboardShortcut("c", modifiers: [.command, .shift])
            item(.pasteEdits, plain: true).keyboardShortcut("v", modifiers: [.command, .shift])
            Button(Self.pasteAll(actions?.picks ?? 0)) { actions?.run(.pasteAll) }.keyboardShortcut("v", modifiers: [.command, .option]).disabled(actions?.enabled.contains(.pasteAll) != true)
            // ⌘Z selbst gehört dem Menü „Bearbeiten“ und kommt als Taste in der Fotoansicht an.
            Button(Self.pasteUndo(actions?.pasted ?? 0)) { actions?.run(.pasteUndo) }.disabled(actions?.enabled.contains(.pasteUndo) != true)
            Divider()
            item(.rotate); item(.compare); item(.protect)
        }
        CommandMenu("Bewerten") {
            item(.manual, plain: true).keyboardShortcut("0")
            item(.vision, plain: true).keyboardShortcut("1")
            Divider()
            item(.lm, plain: true).keyboardShortcut("2")
            item(.openAI, plain: true).keyboardShortcut("3")
            item(.claude, plain: true).keyboardShortcut("4")
        }
        CommandMenu("Fotobuch") {
            item(.book)
            Divider()
            item(.markVariant); item(.compareVariants)
        }
        CommandGroup(replacing: .help) {
            Button("So gestaltest du dein Fotobuch") { actions?.tips() }.disabled(actions == nil)
            Button("Befehle und Tasten suchen") { actions?.search() }.keyboardShortcut("k").disabled(actions == nil)
        }
    }
}
