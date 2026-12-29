import SwiftUI

// Textstile: Schrifteinstellungen mit Namen. Sie gelten für alle Fotobücher auf diesem Mac.
// Ein Text übernimmt beim Zuweisen das Aussehen und merkt sich den Stil nicht. So ändert sich kein fertiges Buch, wenn ein Stil später anders aussieht.

struct TextStyle: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var name: String
    var points = 14.0
    var face = BookCover.Face.modern
    var family: String?
    var bold = false, italic = false
    var align = BookText.Align.left
    var ink = 0x262626
    var back = BookText.Back.none

    static let starters = [TextStyle(name: "Titel", points: 36, bold: true, align: .center), TextStyle(name: "Überschrift", points: 20, bold: true), TextStyle(name: "Fließtext", points: 11)]
    /// Wie Namen verglichen und gespeichert werden.
    static func clean(_ name: String) -> String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    static func same(_ a: String, _ b: String) -> Bool { clean(a).compare(clean(b), options: .caseInsensitive) == .orderedSame }

    /// Ändert nur das Aussehen. Wörter, Lage und Breite bleiben.
    func apply(to text: inout BookText) {
        text.points = points; text.face = face; text.family = family; text.bold = bold; text.italic = italic
        text.align = align; text.ink = ink; text.back = back
    }
    func matches(_ text: BookText) -> Bool { var next = text; apply(to: &next); return next == text }
}
extension TextStyle {
    init(name: String, from text: BookText) {
        self.init(name: Self.clean(name), points: text.points, face: text.face, family: text.family, bold: text.bold, italic: text.italic, align: text.align, ink: text.ink, back: text.back)
    }
}

@MainActor final class TextStyles: ObservableObject {
    static let shared = TextStyles()
    @Published private(set) var list = TextStyle.starters
    private let file: URL
    private var broken = false
    struct Unreadable: LocalizedError { var errorDescription: String? { "Die Datei mit deinen Textstilen lässt sich nicht lesen. Damit nichts verloren geht, wird sie nicht überschrieben." } }
    init(root: URL? = nil) {
        file = (root ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "io.github.stefcollabcode.bildauswahl")).appendingPathComponent("Textstile.json")
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        do { list = try JSONDecoder().decode([TextStyle].self, from: Data(contentsOf: file)) } catch { broken = true }
    }
    func set(_ next: [TextStyle]) throws {
        if broken { throw Unreadable() }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(next).write(to: file, options: .atomic)
        list = next
    }
    func named(_ name: String) -> TextStyle? { list.first { TextStyle.same($0.name, name) } }
    /// Ein Stil mit demselben Namen wird ersetzt und behält seinen Platz in der Liste.
    func save(_ name: String, from text: BookText) throws {
        var new = TextStyle(name: name, from: text), next = list
        if let i = next.firstIndex(where: { TextStyle.same($0.name, name) }) { new.id = next[i].id; next[i] = new } else { next.append(new) }
        try set(next)
    }
}

// MARK: Ansicht

/// Welches Fenster zu den Textstilen offen ist.
enum TextStyleTask: Identifiable {
    case save(BookText, name: String), manage
    var id: String { if case .save = self { return "save" }; return "manage" }
}

/// Zeile „Textstil“ beim markierten Text.
struct TextStyleRow: View {
    @ObservedObject var styles: TextStyles
    let text: BookText
    let choose: (TextStyle) -> Void, ask: (TextStyleTask) -> Void
    var body: some View {
        let now = styles.list.first { $0.matches(text) }
        HStack {
            Text("Textstil"); Spacer()
            Menu(now?.name ?? "Ohne Stil") {
                ForEach(styles.list) { s in Toggle(s.name, isOn: Binding(get: { s.id == now?.id }, set: { _ in choose(s) })) }
                Divider()
                Button("Als Stil sichern …") { ask(.save(text, name: "")) }
                if now == nil, !styles.list.isEmpty {
                    Menu("Stil ersetzen") { ForEach(styles.list) { s in Button("„\(s.name)“ …") { ask(.save(text, name: s.name)) } } }
                }
                Button("Stile verwalten …") { ask(.manage) }
            }.fixedSize().accessibilityLabel("Textstil: " + (now?.name ?? "Ohne Stil"))
        }
    }
}

/// „Neuer Text“. Der Pfeil daneben bietet die Stile an.
struct NewTextButton: View {
    @ObservedObject var styles: TextStyles
    let add: (TextStyle?) -> Void, ask: (TextStyleTask) -> Void
    var body: some View {
        Menu {
            ForEach(styles.list) { s in Button(s.name) { add(s) } }
            Divider()
            Button("Stile verwalten …") { ask(.manage) }
        } label: { Label("Neuer Text", systemImage: "plus") } primaryAction: { add(nil) }
            .fixedSize().help("Klicken für einen Text wie der letzte im Buch, Pfeil für einen Textstil")
    }
}

/// Ein Wort im Aussehen des Stils. Große Schriften erscheinen kleiner, damit die Zeile passt.
struct TextStyleSample: View {
    let style: TextStyle, words: String
    var body: some View {
        var text = BookText(); let _ = style.apply(to: &text); let _ = (text.points = min(24, style.points))
        Text(words).font(Font(text.font as CTFont)).foregroundStyle(Color(cgColor: BookText.color(style.ink))).lineLimit(1)
            .padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 40, alignment: style.align == .left ? .leading : style.align == .center ? .center : .trailing)
            .background(text.light ? Color(white: 0.35) : .white, in: RoundedRectangle(cornerRadius: 5))
            .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(.gray.opacity(0.35)) }
            .accessibilityHidden(true)
    }
}

struct TextStylePanel: View {
    @ObservedObject var styles: TextStyles
    let task: TextStyleTask, close: () -> Void
    @State private var name = ""
    @State private var draft = [TextStyle]()
    @State private var message: String?
    init(styles: TextStyles, task: TextStyleTask, close: @escaping () -> Void) {
        self.styles = styles; self.task = task; self.close = close
        if case .save(_, let name) = task { _name = State(initialValue: name) }
        _draft = State(initialValue: styles.list)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if case .save(let text, _) = task { saving(text) } else { managing }
        }.padding(24).frame(width: 420)
    }
    @ViewBuilder private func saving(_ text: BookText) -> some View {
        let old = styles.named(name), empty = TextStyle.clean(name).isEmpty
        Text("Als Stil sichern").font(.title2.bold())
        TextStyleSample(style: TextStyle(name: "", from: text), words: empty ? "Beispiel" : name)
        TextField("Name", text: $name, prompt: Text("zum Beispiel Kapitelanfang")).textFieldStyle(.roundedBorder)
        if let old { Label("Den Stil „\(old.name)“ gibt es schon. Er wird ersetzt.", systemImage: "exclamationmark.triangle").font(.callout).fixedSize(horizontal: false, vertical: true) }
        note("Der Stil merkt sich Schriftart, Größe, Farbe, Ausrichtung und Hintergrund. Du kannst ihn in allen Fotobüchern verwenden. Schon gestaltete Texte ändern sich nicht.")
        buttons(old == nil ? "Sichern" : "Ersetzen", ready: !empty) { try styles.save(name, from: text) }
    }
    @ViewBuilder private var managing: some View {
        let names = draft.map { TextStyle.clean($0.name).lowercased() }, twice = Set(names).count < names.count
        Text("Textstile verwalten").font(.title2.bold())
        if draft.isEmpty { Text("Es gibt keine Textstile. Gestalte einen Text und wähle „Als Stil sichern …“.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
        else {
            ScrollView {
                VStack(spacing: 14) {
                    ForEach($draft) { $style in
                        VStack(spacing: 6) {
                            HStack {
                                TextField("Name", text: $style.name).textFieldStyle(.roundedBorder)
                                Button { let id = style.id; draft.removeAll { $0.id == id } } label: { Image(systemName: "trash") }.help("Stil löschen").accessibilityLabel("Stil „\(style.name)“ löschen")
                            }
                            TextStyleSample(style: style, words: style.name)
                        }
                    }
                }.padding(2)
            }.frame(height: min(340, Double(draft.count)*92))
        }
        if twice { Label("Jeder Stil braucht einen eigenen Namen.", systemImage: "exclamationmark.triangle").font(.callout) }
        note("Texte in deinen Fotobüchern behalten ihr Aussehen, auch wenn du ihren Stil löschst.")
        buttons("Sichern", ready: !twice && !names.contains("")) { try styles.set(draft.map { var s = $0; s.name = TextStyle.clean(s.name); return s }) }
    }
    private func note(_ words: String) -> some View { Text(words).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
    @ViewBuilder private func buttons(_ title: String, ready: Bool, _ work: @escaping () throws -> Void) -> some View {
        if let message { Text(message).font(.callout).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
        HStack {
            Spacer()
            Button("Abbrechen", action: close).keyboardShortcut(.cancelAction)
            Button(title) { do { try work(); close() } catch { message = "Das Sichern hat nicht geklappt.\n" + error.localizedDescription } }.keyboardShortcut(.defaultAction).disabled(!ready)
        }
    }
}
