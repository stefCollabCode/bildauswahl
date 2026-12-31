import SwiftUI

extension BookDesign {
    /// Wo ein Foto im Buch liegt.
    struct Home {
        let spot: Spot, number: Int
        var title: String { number == 0 ? "Cover" : "Seite \(number)" }
    }
    /// Alle Plätze jedes Fotos, innen in der Reihenfolge der Seiten, danach das Cover mit der Nummer 0.
    var homes: [String: [Home]] {
        var found = [String: [Home]]()
        for (i, p) in book.pages.enumerated() where p.span?.right != true { for (s, photo) in p.photos.enumerated() { if let name = photo?.file { found[name, default: []].append(Home(spot: Spot(page: p.id, slot: s), number: i + 1)) } } }
        for s in book.cover?.photos.indices ?? 0..<0 { if let name = book.cover?.shown(s)?.file { found[name, default: []].append(Home(spot: Spot(page: BookCover.id, slot: s), number: 0)) } }
        return found
    }
    /// Sagt, wo ein Foto überall steht; nil, wenn es höchstens einmal vorkommt.
    func twice(_ name: String) -> String? {
        guard let all = homes[name], all.count > 1 else { return nil }
        return "Dieses Foto steht \(all.count)-mal im Buch: \(Self.places(all)). Ort, Datum und Bildunterschrift gelten für alle, der Ausschnitt für jedes einzeln."
    }
    /// „Seite 3, Seite 12 und Cover“, jede Seite nur einmal.
    static func places(_ homes: [Home]) -> String {
        let names = homes.map(\.title).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        return names.count < 2 ? names.joined() : names.dropLast().joined(separator: ", ") + " und " + names.last!
    }
    /// Setzt ein Foto aus der Liste in ein Feld. Steht es schon woanders im Buch, bleibt es auch dort.
    func bring(_ name: String, to spot: Spot) {
        swapping = nil
        if book[spot.page, spot.slot]?.file == name { page = spot.page; slot = spot.slot; return }
        place(name, spot)
    }
    func show(_ spot: Spot) { swapping = nil; page = spot.page; slot = spot.slot }
    /// Das markierte Feld, wenn noch kein Foto darin steht. Nur dorthin setzt ein Klick ein Foto, sonst würde Ansehen Fotos austauschen.
    var gap: Spot? { photo == nil ? marked : nil }
    var marked: Spot? { page.flatMap { p in slot.map { Spot(page: p, slot: $0) } } }
}

/// Rechte Leiste des Fotobuchs mit drei Tabs, wie das Informationsfenster in Pages.
struct BookSide: View {
    enum Tab: String { case layout, text, photos }
    @ObservedObject var design: BookDesign
    let drag: (String) -> AnyGesture<DragGesture.Value>
    @AppStorage("bookTab") private var tab = Tab.layout
    var body: some View {
        VStack(spacing: 0) {
            Picker("Bereich", selection: $tab) { Text("Layout").tag(Tab.layout); Text("Text").tag(Tab.text); Text("Fotos").tag(Tab.photos) }
                .pickerStyle(.segmented).labelsHidden().padding(.horizontal, 14).padding(.vertical, 10)
            Divider()
            if tab == .layout { BookPanel(design: design) } else if tab == .text { BookTexts(design: design) } else { BookPhotos(design: design, drag: drag) }
        }.frame(maxHeight: .infinity, alignment: .top)
    }
}

/// Alle Fotos des Buchs zum Ziehen auf die Seiten.
struct BookPhotos: View {
    @ObservedObject var design: BookDesign
    let drag: (String) -> AnyGesture<DragGesture.Value>
    @AppStorage("bookPhotosOpen") private var open = false
    /// Ein angeklicktes Foto ohne Platz im Buch.
    @State private var picked: String?
    /// Höhe des Bereichs mit dem großen Foto.
    @State private var tall = 345.0
    private let cell = CGSize(width: 116, height: 84)
    var body: some View {
        let homes = design.homes, rest = design.picks.filter { homes[$0] == nil }, names = open ? rest : design.picks, file = shown(homes)
        GeometryReader { geo in
        VStack(alignment: .leading, spacing: 0) {
            // Derselbe Bereich wie unter „Layout“. In niedrigen Fenstern rollt er, damit die Fotos darunter Platz behalten.
            if let file {
                ScrollView {
                    PhotoDetails(design: design, file: file).id(file).padding(14).onGeometryChange(for: Double.self) { $0.size.height } action: { tall = $0 }
                }.scrollBounceBehavior(.basedOnSize).frame(height: min(tall, geo.size.height*0.62))
                Divider()
            }
            VStack(alignment: .leading, spacing: 8) {
                Picker("Zeigen", selection: $open) {
                    Text("Alle").tag(false); Text("Nicht platziert").tag(true)
                }.pickerStyle(.segmented).labelsHidden()
                // Die Zahlen stehen darunter: Im Umschalter wären sie breiter als die Spalte.
                if !design.picks.isEmpty { Text("\(design.picks.count) \(design.picks.count == 1 ? "Foto" : "Fotos"), \(rest.isEmpty ? "alle platziert" : "\(rest.count.formatted()) nicht platziert")").font(.callout).monospacedDigit() }
                if open, !rest.isEmpty, !design.book.pages.isEmpty {
                    HStack {
                        Button("Alle einsetzen") { design.placeAll() }.help("Füllt leere Felder und hängt neue Seiten an")
                        Spacer(minLength: 6)
                        Button { design.askCleanup() } label: { Label("Löschen …", systemImage: "trash") }.help("Zeigt die nicht platzierten Fotos und legt sie auf Wunsch in den Papierkorb")
                    }
                }
                if !names.isEmpty { Text("Zieh ein Foto von hier auf ein Feld. Das geht auch mehrmals, es bleibt dann an allen Stellen. Zum Tauschen ziehst du im Buch ein Foto auf ein anderes.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }.padding(.horizontal, 14).padding(.vertical, 10)
            if names.isEmpty {
                ContentUnavailableView(design.picks.isEmpty ? "Noch keine Fotos" : "Alle Fotos sind platziert", systemImage: design.picks.isEmpty ? "photo.on.rectangle" : "checkmark.circle",
                                       description: Text(design.picks.isEmpty ? "Hier erscheinen alle Fotos, die du in das Buch einfügst." : "Unter „Alle“ findest du sie weiterhin."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { reader in ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(cell.width), spacing: 10), count: 2), spacing: 10) {
                        ForEach(names, id: \.self) { photo($0, homes[$0] ?? [], $0 == file) }
                    }.padding(.horizontal, 14).padding(.bottom, 14)
                }
                // Der Bereich oben nimmt Platz weg, das angeklickte Foto soll trotzdem zu sehen bleiben.
                .onChange(of: file) { _, now in if let now { Task { reader.scrollTo(now) } } } }
            }
        }.frame(maxHeight: .infinity, alignment: .top)
        }.onChange(of: design.marked) { _, _ in picked = nil }
    }
    /// Welches Foto oben groß steht: das angeklickte ohne Platz, sonst das markierte im Buch.
    private func shown(_ homes: [String: [BookDesign.Home]]) -> String? { picked.flatMap { homes[$0] == nil && design.picks.contains($0) ? $0 : nil } ?? design.photo?.file }
    /// Der Platz, den ein Klick zeigt. Bei mehreren geht jeder weitere Klick zum nächsten.
    private func next(_ homes: [BookDesign.Home]) -> BookDesign.Home? {
        guard let i = homes.firstIndex(where: { $0.spot == design.marked }) else { return homes.first }
        return homes[(i + 1) % homes.count]
    }
    /// „S. 3, 12“ in der Ecke eines Fotos; bei mehr als zwei Plätzen „S. 3 +2“.
    static func badge(_ homes: [BookDesign.Home]) -> String {
        func short(_ h: BookDesign.Home) -> String { h.number == 0 ? "Cover" : "S. \(h.number)" }
        guard let first = homes.first else { return "" }
        if homes.count > 1, homes.allSatisfy({ $0.number == first.number }) { return short(first) + " · \(homes.count)×" }
        return homes.count == 1 ? short(first) : homes.count > 2 ? short(first) + " +\(homes.count - 1)" : short(first) + (homes[1].number == 0 ? ", Cover" : ", \(homes[1].number)")
    }
    private func photo(_ name: String, _ homes: [BookDesign.Home], _ on: Bool) -> some View {
        let ratio = design.aspect(name) ?? 1.5
        let size = ratio > cell.width/cell.height ? CGSize(width: cell.width, height: cell.width/ratio) : CGSize(width: cell.height*ratio, height: cell.height)
        return CroppedPhoto(url: design.url(name), crop: CGRect(x: 0, y: 0, width: 1, height: 1), size: size)
            .overlay { if on { Rectangle().strokeBorder(Color.accentColor, lineWidth: 3) } }
            .frame(width: cell.width, height: cell.height)
            .background(Color.gray.opacity(0.1))
            .overlay(alignment: .bottomTrailing) {
                if !homes.isEmpty { Text(Self.badge(homes)).font(.caption2.weight(.medium)).monospacedDigit().foregroundStyle(.white).padding(.horizontal, 5).padding(.vertical, 2).background(.black.opacity(0.6), in: Capsule()).padding(4) }
            }
            .contentShape(Rectangle())
            .onTapGesture { if let home = next(homes) { picked = nil; design.show(home.spot) } else if let spot = design.gap { picked = nil; design.bring(name, to: spot) } else { picked = name } }
            .simultaneousGesture(TapGesture(count: 2).onEnded { if let home = homes.first(where: { $0.spot == design.marked }) ?? homes.first { design.inspect(home.spot) } })
            .gesture(drag(name))
            .help(design.url(name).lastPathComponent + "\n" + (!homes.isEmpty ? (homes.count > 1 ? "Klicken zeigt nacheinander alle seine Seiten" : "Klicken zeigt das Foto und seine Seite") + ", Doppelklick öffnet „Layout“, Ziehen setzt es noch einmal ein" : design.gap == nil ? "Klicken zeigt das Foto oben groß, Ziehen setzt es in ein Feld" : "Klicken setzt das Foto in das markierte leere Feld"))
            .accessibilityElement().accessibilityAddTraits(.isButton)
            .accessibilityLabel(design.url(name).lastPathComponent + (homes.isEmpty ? ", nicht platziert" : ", " + BookDesign.places(homes)))
            .contextMenu {
                if let spot = design.marked, homes.isEmpty || !on { Button("In das markierte Feld setzen") { design.bring(name, to: spot) } }
                ForEach(homes, id: \.spot) { home in
                    Button(home.title + " zeigen") { design.show(home.spot) }
                    Button(home.number == 0 ? "Vom Cover nehmen" : homes.count > 1 ? "Von Seite \(home.number) nehmen" : "Von der Seite nehmen") { design.clear(home.spot) }
                }
                Button("Aus dem Fotobuch entfernen") { design.remove(name) }
                Divider()
                Button("Ort und Datum festlegen …") { design.note(name) }
                PhotoMapMenu(url: design.url(name))
                Button("Im Finder zeigen") { NSWorkspace.shared.activateFileViewerSelecting([design.url(name)]) }
            }
    }
}
