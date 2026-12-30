import SwiftUI

extension BookDesign {
    /// Wo ein Foto im Buch liegt.
    struct Home {
        let spot: Spot, number: Int
        var title: String { number == 0 ? "Cover" : "Seite \(number)" }
    }
    /// Der Platz jedes Fotos. Nummer 0 ist das Cover.
    var homes: [String: Home] {
        var found = [String: Home]()
        for (i, p) in book.pages.enumerated() { for (s, photo) in p.photos.enumerated() { if let name = photo?.file, found[name] == nil { found[name] = Home(spot: Spot(page: p.id, slot: s), number: i + 1) } } }
        for s in [0, 1] { if let name = book.cover?.shown(s)?.file, found[name] == nil { found[name] = Home(spot: Spot(page: BookCover.id, slot: s), number: 0) } }
        return found
    }
    /// Bringt ein Foto aus der Liste in ein Feld. Liegt es schon auf einer Seite, tauschen beide den Platz, damit keines doppelt im Buch steht.
    func bring(_ name: String, to spot: Spot) {
        swapping = nil
        if let home = homes[name], home.spot != spot { swap(home.spot, spot); return }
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
                if !names.isEmpty { Text("Zieh ein Foto auf ein Feld. Hat es schon einen Platz, tauschen die beiden. So steht jedes Foto nur einmal im Buch.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }.padding(.horizontal, 14).padding(.vertical, 10)
            if names.isEmpty {
                ContentUnavailableView(design.picks.isEmpty ? "Noch keine Fotos" : "Alle Fotos sind platziert", systemImage: design.picks.isEmpty ? "photo.on.rectangle" : "checkmark.circle",
                                       description: Text(design.picks.isEmpty ? "Fotos fügst du mit der rechten Maustaste über „Zu Fotobuch hinzufügen“ ein." : "Unter „Alle“ findest du sie weiterhin."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { reader in ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(cell.width), spacing: 10), count: 2), spacing: 10) {
                        ForEach(names, id: \.self) { photo($0, homes[$0], $0 == file) }
                    }.padding(.horizontal, 14).padding(.bottom, 14)
                }
                // Der Bereich oben nimmt Platz weg, das angeklickte Foto soll trotzdem zu sehen bleiben.
                .onChange(of: file) { _, now in if let now { Task { reader.scrollTo(now) } } } }
            }
        }.frame(maxHeight: .infinity, alignment: .top)
        }.onChange(of: design.marked) { _, _ in picked = nil }
    }
    /// Welches Foto oben groß steht: das angeklickte ohne Platz, sonst das markierte im Buch.
    private func shown(_ homes: [String: BookDesign.Home]) -> String? { picked.flatMap { homes[$0] == nil && design.picks.contains($0) ? $0 : nil } ?? design.photo?.file }
    private func photo(_ name: String, _ home: BookDesign.Home?, _ on: Bool) -> some View {
        let ratio = design.aspect(name) ?? 1.5
        let size = ratio > cell.width/cell.height ? CGSize(width: cell.width, height: cell.width/ratio) : CGSize(width: cell.height*ratio, height: cell.height)
        return CroppedPhoto(url: design.url(name), crop: CGRect(x: 0, y: 0, width: 1, height: 1), size: size)
            .overlay { if on { Rectangle().strokeBorder(Color.accentColor, lineWidth: 3) } }
            .frame(width: cell.width, height: cell.height)
            .background(Color.gray.opacity(0.1))
            .overlay(alignment: .bottomTrailing) {
                if let home { Text(home.number == 0 ? "Cover" : "S. \(home.number)").font(.caption2.weight(.medium)).monospacedDigit().foregroundStyle(.white).padding(.horizontal, 5).padding(.vertical, 2).background(.black.opacity(0.6), in: Capsule()).padding(4) }
            }
            .contentShape(Rectangle())
            .onTapGesture { if let home { picked = nil; design.show(home.spot) } else if let spot = design.gap { picked = nil; design.bring(name, to: spot) } else { picked = name } }
            .simultaneousGesture(TapGesture(count: 2).onEnded { if let home { design.inspect(home.spot) } })
            .gesture(drag(name))
            .help(design.url(name).lastPathComponent + "\n" + (home != nil ? "Klicken zeigt das Foto und seine Seite, Doppelklick öffnet „Layout“, Ziehen tauscht" : design.gap == nil ? "Klicken zeigt das Foto oben groß, Ziehen setzt es in ein Feld" : "Klicken setzt das Foto in das markierte leere Feld"))
            .accessibilityElement().accessibilityAddTraits(.isButton)
            .accessibilityLabel(design.url(name).lastPathComponent + (home.map { ", " + $0.title } ?? ", nicht platziert"))
            .contextMenu {
                if let spot = design.marked, home == nil || !on { Button("In das markierte Feld setzen") { design.bring(name, to: spot) } }
                if let home {
                    Button(home.title + " zeigen") { design.show(home.spot) }
                    Button(home.number == 0 ? "Vom Cover nehmen" : "Von der Seite nehmen") { design.clear(home.spot) }
                }
                Button("Aus dem Fotobuch entfernen") { design.remove(name) }
                Divider()
                Button("Ort und Datum festlegen …") { design.note(name) }
                PhotoMapMenu(url: design.url(name))
                Button("Im Finder zeigen") { NSWorkspace.shared.activateFileViewerSelecting([design.url(name)]) }
            }
    }
}
