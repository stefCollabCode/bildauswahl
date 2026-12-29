import SwiftUI

// Textstile: Schrifteinstellungen mit Namen. Sie gelten für alle Fotobücher auf diesem Mac.
// Ein Text übernimmt beim Zuweisen das Aussehen und merkt sich nur, welcher Stil es war. So ändert sich kein fertiges Buch, wenn ein Stil später anders aussieht.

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

    private static func fixed(_ n: Int) -> UUID { UUID(uuidString: "B11DA05A-0000-4000-8000-00000000000\(n)")! }
    // Feste Kennungen, damit ein Text seinen Stil auch nach einem Neustart wiederfindet.
    static let starters = [TextStyle(id: fixed(1), name: "Titel", points: 36, bold: true, align: .center), TextStyle(id: fixed(2), name: "Überschrift", points: 20, bold: true), TextStyle(id: fixed(3), name: "Fließtext", points: 11)]
    /// „Ohne Stil“: die Grundeinstellungen eines Textes.
    static let none = TextStyle(id: fixed(0), name: "Ohne Stil")
    /// Wie Namen verglichen und gespeichert werden.
    static func clean(_ name: String) -> String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    static func same(_ a: String, _ b: String) -> Bool { clean(a).compare(clean(b), options: .caseInsensitive) == .orderedSame }

    /// Ändert nur das Aussehen. Wörter, Lage und Breite bleiben.
    func apply(to text: inout BookText) {
        text.points = points; text.face = face; text.family = family; text.bold = bold; text.italic = italic
        text.align = align; text.ink = ink; text.back = back
    }
    /// Gibt dem Text das Aussehen und merkt sich den Stil.
    func assign(to text: inout BookText) { apply(to: &text); text.style = id }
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
    /// Der Stil eines Textes und ob der Text inzwischen davon abweicht. nil heißt: ohne Stil.
    func current(_ text: BookText) -> (style: TextStyle, changed: Bool)? {
        if text.style == TextStyle.none.id { return nil }
        if let own = list.first(where: { $0.id == text.style }) { return (own, !own.matches(text)) }
        return list.first { $0.matches(text) }.map { ($0, false) }
    }
    func named(_ name: String) -> TextStyle? { list.first { TextStyle.same($0.name, name) } }
    /// Ein Stil mit demselben Namen wird ersetzt und behält seinen Platz in der Liste.
    @discardableResult func save(_ name: String, from text: BookText) throws -> TextStyle {
        var new = TextStyle(name: name, from: text), next = list
        if let i = next.firstIndex(where: { TextStyle.same($0.name, name) }) { new.id = next[i].id; next[i] = new } else { next.append(new) }
        try set(next)
        return new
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
        let now = styles.current(text), title = now.map { $0.style.name + ($0.changed ? " (geändert)" : "") } ?? "Ohne Stil"
        HStack {
            Text("Textstil"); Spacer()
            Menu(title) {
                Toggle("Ohne Stil", isOn: Binding(get: { now == nil }, set: { _ in choose(.none) }))
                ForEach(styles.list) { s in Toggle(s.name, isOn: Binding(get: { s.id == now?.style.id && now?.changed == false }, set: { _ in choose(s) })) }
                Divider()
                Button("Als Stil sichern …") { ask(.save(text, name: "")) }
                if now == nil || now?.changed == true, !styles.list.isEmpty {
                    Menu("Stil ersetzen") { ForEach(styles.list) { s in Button("„\(s.name)“ …") { ask(.save(text, name: s.name)) } } }
                }
                Button("Stile verwalten …") { ask(.manage) }
            }.fixedSize().accessibilityLabel("Textstil: " + title).help(now?.changed == true ? "Der Text sieht anders aus als sein Stil. Wähle den Stil noch einmal, um ihn anzugleichen." : "Aussehen aus einem gesicherten Stil übernehmen")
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
            .fixedSize().help("Danach auf die Stelle im Buch klicken. Der Pfeil bietet Textstile an.")
    }
}

/// Schriftart, Größe, Ausrichtung, Farbe und Hintergrund. Beim markierten Text und beim Bearbeiten eines Stils gleich.
struct TextLook: View {
    @Binding var style: TextStyle
    var body: some View {
        FontChooser(family: style.family, face: style.face) { family, face in var next = style; next.family = family; if let face { next.face = face }; style = next }
        HStack {
            Picker("Schriftgröße", selection: $style.points) { ForEach(Set(BookText.sizes + [style.points]).sorted(), id: \.self) { Text("\(Int($0.rounded())) pt").tag($0) } }.pickerStyle(.menu)
            Toggle(isOn: $style.bold) { Image(systemName: "bold") }.help("Fett").accessibilityLabel("Fett")
            Toggle(isOn: $style.italic) { Image(systemName: "italic") }.help("Kursiv, falls die Schrift das hat").accessibilityLabel("Kursiv")
        }.toggleStyle(.button)
        Picker("Ausrichtung", selection: $style.align) { ForEach(BookText.Align.allCases, id: \.self) { Image(systemName: $0.icon).accessibilityLabel($0.title).tag($0) } }.pickerStyle(.segmented)
        InkRow(inks: BookText.inks, chosen: style.ink) { style.ink = $0 }
        Picker("Hintergrund", selection: $style.back) { ForEach(BookText.Back.allCases, id: \.self) { Text($0.title).tag($0) } }.pickerStyle(.menu)
    }
}

/// Ein Wort im Aussehen des Stils. Schriften über `limit` erscheinen kleiner, damit die Zeile passt.
struct TextStyleSample: View {
    let style: TextStyle, words: String
    var limit = 24.0
    var body: some View {
        let text: BookText = { var t = BookText(); style.apply(to: &t); t.points = min(limit, style.points); return t }()
        let field = style.back == .field, shade = style.back == .shadow
        Text(words).font(Font(text.font as CTFont)).foregroundStyle(Color(cgColor: BookText.color(style.ink))).lineLimit(1).minimumScaleFactor(0.3)
            .shadow(color: shade ? (text.light ? .black.opacity(0.75) : .white) : .clear, radius: shade ? 4 : 0)
            .padding(.horizontal, field ? 8 : 0).padding(.vertical, field ? 3 : 0)
            .background { if field { RoundedRectangle(cornerRadius: 4).fill(Color(white: text.light ? 0.13 : 1).opacity(0.86)) } }
            .padding(.horizontal, 10).padding(.vertical, 5)
            .frame(maxWidth: .infinity, minHeight: 40, alignment: style.align == .left ? .leading : style.align == .center ? .center : .trailing)
            // Feld und Schatten sind erst auf einem Foto zu erkennen, deshalb steht dann eine Landschaft dahinter.
            .background {
                if field || shade { LinearGradient(colors: [Color(red: 0.55, green: 0.68, blue: 0.8), Color(red: 0.42, green: 0.52, blue: 0.42)], startPoint: .top, endPoint: .bottom) }
                else { text.light ? Color(white: 0.35) : .white }
            }
            .clipShape(RoundedRectangle(cornerRadius: 5))
            .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(.gray.opacity(0.35)) }
            .accessibilityHidden(true)
    }
}

struct TextStylePanel: View {
    @ObservedObject var styles: TextStyles
    let task: TextStyleTask, saved: (TextStyle) -> Void, close: () -> Void
    @State private var name = ""
    @State private var draft = [TextStyle]()
    /// Der Stil, dessen Einstellungen aufgeklappt sind.
    @State private var open: UUID?
    @State private var message: String?
    init(styles: TextStyles, task: TextStyleTask, open: UUID? = nil, saved: @escaping (TextStyle) -> Void = { _ in }, close: @escaping () -> Void) {
        self.styles = styles; self.task = task; self.saved = saved; self.close = close
        if case .save(_, let name) = task { _name = State(initialValue: name) }
        _draft = State(initialValue: styles.list); _open = State(initialValue: open)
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
        buttons(old == nil ? "Sichern" : "Ersetzen", ready: !empty) { saved(try styles.save(name, from: text)) }
    }
    @ViewBuilder private var managing: some View {
        let names = draft.map { TextStyle.clean($0.name).lowercased() }, twice = Set(names).count < names.count
        Text("Textstile verwalten").font(.title2.bold())
        if draft.isEmpty { Text("Es gibt keine Textstile. Gestalte einen Text und wähle „Als Stil sichern …“.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
        else {
            ScrollViewReader { reader in ScrollView {
                VStack(spacing: 14) {
                    ForEach($draft) { $style in
                        let editing = open == style.id
                        VStack(alignment: .leading, spacing: editing ? 10 : 6) {
                            HStack {
                                TextField("Name", text: $style.name).textFieldStyle(.roundedBorder)
                                Button { open = editing ? nil : style.id } label: { Image(systemName: editing ? "chevron.up" : "pencil") }.help(editing ? "Einstellungen schließen" : "Aussehen bearbeiten").accessibilityLabel(editing ? "Einstellungen schließen" : "Stil „\(style.name)“ bearbeiten")
                                Button { let id = style.id; draft.removeAll { $0.id == id } } label: { Image(systemName: "trash") }.help("Stil löschen").accessibilityLabel("Stil „\(style.name)“ löschen")
                            }
                            TextStyleSample(style: style, words: style.name, limit: editing ? 96 : 24)
                                .contentShape(Rectangle()).onTapGesture { open = editing ? nil : style.id }
                            if editing { TextLook(style: $style); Divider() }
                        }
                    }
                }.padding(2)
            }.frame(height: min(440, Double(draft.count)*92 + (open == nil ? 0 : 280)))
                .onChange(of: open) { _, now in if let now { DispatchQueue.main.async { reader.scrollTo(now, anchor: .top) } } } }
        }
        if twice { Label("Jeder Stil braucht einen eigenen Namen.", systemImage: "exclamationmark.triangle").font(.callout) }
        note("Texte in deinen Fotobüchern behalten ihr Aussehen, auch wenn du ihren Stil änderst oder löschst. Zum Angleichen wählst du den Stil beim Text noch einmal aus.")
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
