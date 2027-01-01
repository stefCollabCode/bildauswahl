import SwiftUI
import UniformTypeIdentifiers

// Bereich „Karten“: Etappen einer Tour ansehen, korrigieren und in ein Fotobuch einfügen.

extension Stage {
    var menuTitle: String { whole != nil ? "Übersichtskarte" : "Etappe \(number)" + (title.isEmpty ? "" : ": " + title) }
}
extension Tour {
    /// Alle Karten der Tour. Ab zwei Etappen kommt die Übersichtskarte zuerst.
    var cards: [UUID] { (stages.count > 1 ? [id] : []) + stages.map(\.id) }
}

/// Kartenbild ohne Infofeld. Zeichnet im Hintergrund neu, sobald sich etwas ändert, und zeigt bis dahin das alte Bild.
struct StageMapImage: View {
    let map: StageMap, width: Double
    var store = TileStore.shared
    @State private var bitmap: CGImage?
    @State private var problem: String?
    @State private var round = 0
    /// Stil des Bildes, das gerade zu sehen ist.
    @State private var shown: MapStyle?
    @Environment(\.bookPlain) private var plain
    @Environment(\.bookCoarse) private var coarse
    @Environment(\.bookSmall) private var small
    var body: some View {
        // Stufen, damit nicht jede kleine Größenänderung neu gezeichnet wird.
        let steps = [700, 1300, 2000, 2800] + (plain ? [4200] : []), pixels = steps.first { Double($0) >= width/coarse*1.8 } ?? steps.last!
        ZStack {
            Color(red: 0.97, green: 0.96, blue: 0.93)
            if let bitmap { Image(decorative: bitmap, scale: 1).resizable().interpolation(.high) }
            if small, bitmap == nil { Image(systemName: "map").foregroundStyle(.secondary) }
            else if let problem, bitmap == nil {
                VStack(spacing: 8) {
                    Label(problem, systemImage: "wifi.exclamationmark").font(.callout).multilineTextAlignment(.center)
                    Button("Noch einmal versuchen") { self.problem = nil; round += 1 }
                }.padding(20)
            } else if bitmap == nil { ProgressView() }
            // Der neue Stil lädt noch, bis dahin steht die alte Karte da.
            else if shown != map.style, !small {
                if let problem { Label(problem, systemImage: "wifi.exclamationmark").font(.callout).padding(10).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8)).padding(20) }
                else { ProgressView().padding(12).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8)) }
            }
        }.frame(width: width, height: width*map.format.height/map.format.width)
        .task(id: "\(map.key)|\(pixels)|\(round)") {
            let map = map, store = store
            do {
                // Beim Ziehen im Farbwähler nicht jede Zwischenfarbe zeichnen.
                if bitmap != nil { try await Task.sleep(for: .seconds(0.15)) }
                let data = try await store.data(map)
                let work = Task.detached(priority: .userInitiated) { Task.isCancelled ? nil : map.image(data, width: pixels, info: false) }
                let image = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
                if !Task.isCancelled, let image { bitmap = image; shown = map.style; problem = nil }
            } catch { if !Task.isCancelled { problem = error.localizedDescription } }
        }
    }
}

/// Das Infofeld, gezeichnet wie im Druck.
struct StageInfoView: View {
    let map: StageMap, scale: Double
    /// Platz für den Schatten.
    static let edge = 3.0
    var body: some View {
        let size = map.infoSize
        Canvas { context, _ in
            context.withCGContext { c in c.scaleBy(x: scale, y: scale); map.drawInfo(c, at: CGPoint(x: Self.edge, y: Self.edge)) }
        }.frame(width: (size.width + 2*Self.edge)*scale, height: (size.height + 2*Self.edge)*scale)
    }
}

/// Fertige Karte mit Infofeld, an der Schnittkante beschnitten.
struct StagePhoto: View {
    let map: StageMap, scale: Double
    var store = TileStore.shared
    var body: some View {
        let trim = map.format.trim, spot = map.infoFrame.origin
        ZStack(alignment: .topLeading) {
            StageMapImage(map: map, width: map.format.width*scale, store: store).id(map.stage.id)
            StageInfoView(map: map, scale: scale).offset(x: (spot.x - StageInfoView.edge)*scale, y: (spot.y - StageInfoView.edge)*scale)
        }
        .offset(x: -map.format.bleed*scale, y: -map.format.bleed*scale)
        .frame(width: trim.width*scale, height: trim.height*scale, alignment: .topLeading).clipped()
        .shadow(color: .black.opacity(0.25), radius: 3, y: 1).environment(\.colorScheme, .light)
    }
}

/// Kartenseite im Fotobuch mit verschiebbarem Infofeld. Rechnet auf der ganzen Druckfläche.
struct BookMapView: View {
    @ObservedObject var design: BookDesign
    let sheet: BookSheet, scale: Double
    @ObservedObject private var tours = TourShelf.shared
    @State private var drag: CGPoint?
    var body: some View {
        let format = design.format, wide = format.width*scale
        ZStack(alignment: .topLeading) {
            if let map = tours.map(sheet, design.book, format) {
                StageMapImage(map: map, width: wide).contentShape(Rectangle()).onTapGesture { pick() }
                    .contextMenu { if design.copied { Button("Text einfügen") { design.pasteText(sheet.id) } } }
                    .accessibilityElement().accessibilityLabel("Karte, " + map.stage.menuTitle)
                let home = map.infoFrame.origin, at = drag ?? home, edge = StageInfoView.edge
                if !map.bare { StageInfoView(map: map, scale: scale)
                    .overlay { if design.page == sheet.id { RoundedRectangle(cornerRadius: 1.8*scale).strokeBorder(Color.accentColor, lineWidth: drag == nil ? 1 : 2).padding(edge*scale) } }
                    .contentShape(Rectangle()).onHover { inside in (inside ? NSCursor.openHand : NSCursor.arrow).set() }
                    .onTapGesture { pick() }
                    .highPriorityGesture(DragGesture(minimumDistance: 2, coordinateSpace: .named("book")).onChanged { v in
                        design.infoMoves = true; pick(); drag = map.clamped(CGPoint(x: home.x + v.translation.width/scale, y: home.y + v.translation.height/scale))
                    }.onEnded { _ in if let drag { design.moveInfo(sheet.id, drag) }; drag = nil; DispatchQueue.main.async { design.infoMoves = false } })
                    .offset(x: (at.x - edge)*scale, y: (at.y - edge)*scale)
                    .help("Mit der Maus verschieben")
                    .accessibilityElement().accessibilityLabel("Infofeld, " + map.stage.menuTitle) }
            } else {
                Color.gray.opacity(0.12).frame(width: wide, height: format.height*scale)
                Label("Etappe fehlt", systemImage: "map").font(.callout).foregroundStyle(.secondary).frame(width: wide, height: format.height*scale).allowsHitTesting(false)
            }
        }.frame(width: wide, height: format.height*scale, alignment: .topLeading)
    }
    private func pick() { if design.page != sheet.id || design.slot != nil || design.text != nil || design.swapping != nil { design.page = sheet.id; design.slot = nil; design.text = nil; design.swapping = nil } }
}

/// Einstellungen einer Kartenseite rechts neben dem Buch.
struct MapPanel: View {
    @ObservedObject var design: BookDesign
    let sheet: BookSheet
    @ObservedObject private var tours = TourShelf.shared
    var body: some View {
        if let map = tours.map(sheet, design.book, design.format), let tour = tours.tour(of: map.stage.id) {
            Text(map.stage.menuTitle).font(.callout.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
            Divider()
            PanelHead("Infofeld")
            Toggle("Infofeld anzeigen", isOn: Binding(get: { !map.bare }, set: { design.showInfo(sheet.id, $0) })).help("Das weiße Feld mit Strecke, Datum und Zahlen, nur auf dieser Karte")
            Button("Angaben ändern …") { design.openTour(tour.id) }.controlSize(.small)
            if !map.bare {
                PanelPart("Lage auf der Karte")
                HStack(spacing: 6) {
                    corner(map, .topLeft, "arrow.up.left", "Oben links"); corner(map, .topRight, "arrow.up.right", "Oben rechts")
                    corner(map, .bottomLeft, "arrow.down.left", "Unten links"); corner(map, .bottomRight, "arrow.down.right", "Unten rechts")
                    Button("Automatisch") { design.moveInfo(sheet.id, nil) }.disabled(sheet.map?.spot == nil).help("Die Ecke, in der am wenigsten Strecke verdeckt ist")
                }.controlSize(.small)
                PanelNote("Du kannst das Feld auch auf der Karte an eine andere Stelle ziehen.")
                InfoLettering(design: design)
            }
            Divider()
            PanelHead("Karte")
            PanelNote("Zieh die Karte mit der Maus auf eine andere Seite, dann tauschen beide Seiten den Platz.")
            if map.stage.whole == nil { StageScale(stage: map.stage, common: tours.scale(design.book, design.format) ?? map.scale, format: design.format) { s in tours.change(stage: map.stage.id) { $0.scale = s } } }
            PanelRow("Stil") { PanelMenu(options: MapStyle.allCases.map { ($0, $0.title) }, chosen: tour.style ?? .terrain, name: "Stil") { s in tours.change(tour.id) { $0.style = s } } }.help(StylePicker.hint)
            Text(map.stage.whole != nil ? "Die Übersichtskarte hat einen eigenen Maßstab, damit alle Etappen darauf passen. Der Stil gilt für alle Karten der Tour." : "Der Maßstab gilt nur für diese Etappe, der Stil für alle Karten der Tour.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if !Tour.fits(map.stage, map.scale, design.format) { TooBig() }
            RouteColor(design: design)
        } else {
            Text("Die Etappe zu dieser Karte wurde gelöscht. Du kannst die Seite entfernen.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
    private func corner(_ map: StageMap, _ c: StageMap.Corner, _ icon: String, _ name: String) -> some View {
        Button { design.moveInfo(sheet.id, map.corner(c)) } label: { Image(systemName: icon) }.help(name).accessibilityLabel("Infofeld " + name.lowercased())
    }
}
/// Schrift im Infofeld für alle Karten im Buch.
struct InfoLettering: View {
    @ObservedObject var design: BookDesign
    var body: some View {
        let now = design.book.signs ?? MapLettering()
        PanelPart("Schrift")
        FontChooser(family: now.family, face: now.face) { family, face in design.setSigns { $0.family = family; if let face { $0.face = face } } }
        SizeRow(sizes: MapLettering.sizes, points: now.points) { v in design.setSigns { $0.points = v } }
        ColorRows(title: "Textfarbe", chosen: now.ink, plain: MapLettering.plainInk, reset: { design.setSigns { $0.ink = nil } }) { v, live in design.setSigns(live ? "ink" : nil) { $0.ink = v } }
        if MapLettering.faint(now.ink) { PanelNote("Diese Farbe ist auf dem weißen Infofeld kaum zu lesen.", warn: true) }
        if now != MapLettering(route: now.route) { Button("Zurücksetzen") { design.setSigns { $0 = MapLettering(route: $0.route) } }.controlSize(.small).help("Wieder „Modern“ in 11 pt mit automatischer Farbe") }
        PanelNote("Die Schrift gilt für alle Karten in diesem Buch. Etappe und Datum haben die Farbe der Route.")
    }
}
/// Farbe der Route für alle Karten im Buch.
struct RouteColor: View {
    @ObservedObject var design: BookDesign
    var body: some View {
        let now = design.book.signs ?? MapLettering()
        ColorRows(title: "Farbe der Route", chosen: now.route, plain: MapLettering.plainRoute, reset: { design.setSigns { $0.route = nil } }) { v, live in design.setSigns(live ? "route" : nil) { $0.route = v } }
        if MapLettering.faint(now.route) { PanelNote("Etappe und Datum sind in dieser Farbe auf dem weißen Infofeld kaum zu lesen.", warn: true) }
        PanelNote("Gilt für alle Karten in diesem Buch, auch für Etappe und Datum im Infofeld und die Nummern auf der Übersichtskarte und in der Etappenliste.")
    }
}
/// Auswahl des Maßstabs für eine einzelne Etappe.
struct StageScale: View {
    let stage: Stage, common: Double, format: BookFormat, set: (Double?) -> Void
    var body: some View {
        PanelRow("Maßstab") {
            PanelMenu(options: [(Double?.none, "Tour (\(Tour.text(common)))")] + Tour.choices(stage, format).map { (Double?.some($0), Tour.text($0)) }, chosen: stage.scale, name: "Maßstab", choose: set)
        }.help("Nur für diese Etappe. Je kleiner die Zahl hinter dem Doppelpunkt, desto größer ist die Strecke zu sehen.")
    }
}
/// Auswahl des Aussehens für alle Karten einer Tour.
struct StylePicker: View {
    let tour: Tour, set: (MapStyle) -> Void
    var body: some View {
        Picker("Stil", selection: Binding(get: { tour.style ?? .terrain }, set: set)) { ForEach(MapStyle.allCases, id: \.self) { Text($0.title).tag($0) } }
            .pickerStyle(.menu).help(Self.hint)
    }
    static let hint = "Gilt für alle Karten dieser Tour. „Gelände“ zeigt Berge und Täler, „Vereinfacht“ ist hell und ruhig."
}
private struct TooBig: View {
    var body: some View {
        Label("Bei diesem Maßstab passt die Strecke nicht ganz auf die Seite.", systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
    }
}

/// Name für eine neue Tour.
struct NewTourPanel: View {
    let create: (String) -> Void, close: () -> Void
    @State private var name = ""
    var body: some View {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        VStack(alignment: .leading, spacing: 14) {
            Label("Neue Tour", systemImage: "map").font(.title2.bold())
            TextField("Name, zum Beispiel „Norwegen 2026“", text: $name).textFieldStyle(.roundedBorder)
            Text("Danach lädst du die Etappen aus komoot oder fügst GPX-Dateien hinzu.").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Abbrechen", action: close).keyboardShortcut(.cancelAction)
                Button("Anlegen") { create(title) }.keyboardShortcut(.defaultAction).disabled(title.isEmpty)
            }
        }.padding(24).frame(width: 420)
    }
}

/// Textfeld für eine Zahl oder Zeit. Zählt schon beim Tippen, weil ein Klick auf einen Knopf das Feld sonst nicht übernimmt.
private struct FactField: View {
    let title: String, unit: String, value: Double?, show: (Double) -> String, read: (String) -> Double?, set: (Double?) -> Void
    var optional = true
    @State private var text = ""
    @FocusState private var focused: Bool
    private var wrong: Bool { !text.isEmpty && read(text) == nil }
    var body: some View {
        PanelRow(title) { HStack {
            TextField(title, text: $text).labelsHidden().textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).frame(width: 84).focused($focused)
                .overlay { if wrong { RoundedRectangle(cornerRadius: 5).strokeBorder(.orange, lineWidth: 1.5) } }
            Text(unit).foregroundStyle(.secondary)
        } }
        .onAppear { fill() }.onChange(of: value) { _, _ in if !focused { fill() } }.onChange(of: focused) { _, now in if !now { fill() } }
        .onChange(of: text) { _, now in
            guard focused else { return }
            if now.trimmingCharacters(in: .whitespaces).isEmpty { if optional { set(nil) } } else if let v = read(now), value.map(show) != now { set(v) }
        }
    }
    private func fill() { text = value.map(show) ?? "" }
}
/// Liest deutsche Zahlen („1.234,5“) und Zeiten („5:42“).
enum FactText {
    static func number(_ s: String) -> Double? {
        let s = s.trimmingCharacters(in: .whitespaces)
        // Punkte trennen Tausender, wenn genau drei Ziffern folgen, sonst sind sie als Komma gemeint.
        let plain = s.range(of: #"^\d{1,3}(\.\d{3})+(,\d*)?$"#, options: .regularExpression) != nil ? s.replacingOccurrences(of: ".", with: "") : s
        return Double(plain.replacingOccurrences(of: ",", with: ".")).flatMap { $0.isFinite && $0 >= 0 && $0 < 100_000 ? $0 : nil }
    }
    static func time(_ s: String) -> Double? {
        let p = s.trimmingCharacters(in: .whitespaces).split(separator: ":", omittingEmptySubsequences: false)
        guard p.count == 2, let h = Int(p[0]), let m = Int(p[1]), p[1].count == 2, (0...999).contains(h), (0..<60).contains(m) else { return nil }
        return Double(h*3600 + m*60)
    }
    static func show(time s: Double) -> String { let m = Int((s/60).rounded()); return "\(m/60):" + String(format: "%02d", m % 60) }
    static func show(km m: Double) -> String { (m/1000).formatted(.number.precision(.fractionLength(0...1)).grouping(.never).locale(Locale(identifier: "de_DE"))) }
}

/// Die geöffnete Tour: links die Etappen, in der Mitte die Karte, rechts die Angaben.
struct TourView: View {
    @ObservedObject var shelf: TourShelf
    let id: UUID, books: [BookShelf.Info]
    let insert: ([UUID], UUID) -> Void
    var komoot: () -> Void = {}
    var store = TileStore.shared
    @State private var chosen: UUID?
    /// Übersicht mit allen Karten oder eine Etappe mit ihren Angaben.
    @State var single = false
    @State private var deleting: Stage?
    @State private var reading = false
    private let format = BookFormat.all[0]
    static let gpx = UTType(filenameExtension: "gpx") ?? .xml

    var body: some View {
        if let tour = shelf[id] {
            Group {
                if tour.stages.isEmpty || !single {
                    ZStack { if tour.stages.isEmpty { empty } else { overview(tour) } }.floatingBar(.top) { bar(tour) }.clearTopEdge()
                } else {
                    // Hier rollt nur die schmale Liste. Liefe sie unter der Leiste weiter, schiene ihre Kante hinter den Knöpfen durch.
                    VStack(spacing: 0) { bar(tour); Divider(); details(tour) }.background(Color(nsColor: .underPageBackgroundColor))
                }
            }
            .dropDestination(for: URL.self) { urls, _ in
                let files = urls.filter { $0.pathExtension.lowercased() == "gpx" }
                guard !files.isEmpty else { return false }; add(files); return true
            }
            .confirmationDialog("Etappe löschen?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { stage in
                Button("Löschen", role: .destructive) { shelf.change(id) { $0.stages.removeAll { $0.id == stage.id } } }
                Button("Abbrechen", role: .cancel) {}
            } message: { Text("„\($0.menuTitle)“ verschwindet aus dieser Tour. Eine Kartenseite dazu im Fotobuch bleibt dann leer. Die GPX-Datei bleibt erhalten.") }
        }
    }
    /// Eine Etappe oder die Übersichtskarte: links die Liste, in der Mitte die Karte, rechts die Angaben.
    private func details(_ tour: Tour) -> some View {
        HStack(spacing: 0) {
            list(tour).frame(width: 250); Divider()
            if chosen == tour.id, tour.stages.count > 1, let whole = shelf.overview(tour, format) {
                preview(tour.map(whole, format))
                wholeDetails(tour).frame(width: 260).glassPanel().padding([.vertical, .trailing], Glass.gap)
            } else if let stage = tour.stages.first(where: { $0.id == chosen }) ?? tour.stages.first {
                let map = tour.map(stage, format)
                preview(map)
                details(tour, stage, map).frame(width: 260).glassPanel().padding([.vertical, .trailing], Glass.gap).id(stage.id)
            }
        }
    }
    private func choose() {
        let p = NSOpenPanel(); p.allowsMultipleSelection = true; p.canChooseDirectories = false; p.allowedContentTypes = [Self.gpx]
        p.message = "Wähle die GPX-Dateien deiner Etappen. Du kannst mehrere auf einmal markieren."; p.prompt = "Hinzufügen"
        p.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        if p.runModal() == .OK { add(p.urls) }
    }
    private func add(_ files: [URL]) {
        reading = true
        Task {
            let fresh = await shelf.add(files.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }, to: id)
            reading = false; if let first = fresh.first { chosen = first; single = false; await shelf.findNames(id) }
        }
    }
    private func bookMenu(_ title: String, _ stages: [Stage]) -> some View { bookMenu(title, stages.map(\.id)) }
    private func bookMenu(_ title: String, _ cards: [UUID]) -> some View {
        Menu(title) {
            ForEach(books) { book in Button(book.name) { insert(cards, book.id) } }
            if books.isEmpty { Text("Lege zuerst links ein Fotobuch an.") }
        }
    }
    private func bar(_ tour: Tour) -> some View {
        HStack(spacing: 12) {
            if !tour.stages.isEmpty {
                Picker("Ansicht", selection: $single) { Text("Übersicht").tag(false); Text("Einzeln").tag(true) }.pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            Menu {
                Button("Aus komoot laden …", action: komoot)
                Button("GPX-Dateien …") { choose() }
            } label: { Label("Hinzufügen", systemImage: "plus") }.fixedSize().disabled(reading).help("Etappen aus komoot oder als GPX-Dateien hinzufügen")
            if reading || shelf.naming.contains(id) { ProgressView().controlSize(.small); Text(reading ? "Dateien werden gelesen …" : "Orte werden gesucht …").foregroundStyle(.secondary) }
            else if tour.stages.contains(where: { $0.start.isEmpty || $0.goal.isEmpty }) { Button("Orte suchen") { Task { await shelf.findNames(id) } }.help("Fehlende Start- und Zielorte bei Apple nachschlagen. Dafür gehen gerundete Koordinaten an Apple.") }
            if tour.astray { Button("Nach Datum ordnen") { shelf.change(id) { $0.orderByDate() } }.help("Die Etappen nach ihrem Aufnahmedatum ordnen und neu von 1 an nummerieren") }
            Spacer()
            if !tour.stages.isEmpty {
                StylePicker(tour: tour) { s in shelf.change(id) { $0.style = s } }.fixedSize()
                Picker("Maßstab", selection: Binding(get: { tour.scale }, set: { s in shelf.change(id) { $0.scale = s } })) {
                    Text("Automatisch (\(Tour.text(tour.automatic(format))))").tag(Double?.none)
                    Divider()
                    ForEach(Tour.scales, id: \.self) { Text(Tour.text($0)).tag(Double?.some($0)) }
                }.fixedSize().help("Gilt für alle Karten dieser Tour, außer für Etappen mit eigenem Maßstab. Automatisch heißt: so genau wie möglich, ohne dass eine Etappe über die Seite hinausragt.")
                bookMenu(tour.stages.count == 1 ? "Karte ins Fotobuch" : "Alle \(tour.cards.count) ins Fotobuch", tour.cards).fixedSize()
            }
        }.lineLimit(1).padding(.horizontal, 14).padding(.vertical, 9)
    }
    private var empty: some View {
        ContentUnavailableView {
            Label("Noch keine Etappen", systemImage: "map")
        } description: {
            VStack(alignment: .leading, spacing: 6) {
                Text("Lade alle Etappen einer komoot-Collection auf einmal oder wähle einzelne geplante und gefahrene Touren. Du meldest dich dafür bei komoot an.")
                Text("Hast du die Strecken schon als GPX-Dateien, kannst du sie auch hinzufügen oder in dieses Fenster ziehen.").padding(.top, 6)
            }.multilineTextAlignment(.leading).frame(maxWidth: 420, alignment: .leading)
        } actions: {
            Button("Aus komoot laden …", action: komoot).buttonStyle(.borderedProminent).disabled(reading)
            Button("GPX-Dateien hinzufügen …") { choose() }.disabled(reading)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    /// Alle Etappen als fertige Karten, so wie sie gedruckt werden.
    private func overview(_ tour: Tour) -> some View {
        GeometryReader { geo in
            let gap = 22.0, columns = max(1, Int((geo.size.width - gap)/(400 + gap))), wide = max(200, min(640, (geo.size.width - gap*Double(columns + 1))/Double(columns)))
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(wide), spacing: gap), count: columns), spacing: gap) {
                    if tour.stages.count > 1, let whole = shelf.overview(tour, format) {
                        Button { chosen = tour.id; single = true } label: {
                            StagePhoto(map: tour.map(whole, format), scale: wide/format.trim.width, store: store).contentShape(Rectangle())
                        }.buttonStyle(.plain).help("Übersichtskarte mit allen Etappen").accessibilityLabel("Übersichtskarte")
                            .contextMenu { bookMenu("Ins Fotobuch einfügen", [tour.id]) }
                    }
                    ForEach(tour.stages) { stage in
                        Button { chosen = stage.id; single = true } label: {
                            StagePhoto(map: tour.map(stage, format), scale: wide/format.trim.width, store: store).contentShape(Rectangle())
                        }.buttonStyle(.plain).help("Öffnen, um Angaben zu ändern").accessibilityLabel(stage.menuTitle)
                            .contextMenu { bookMenu("Ins Fotobuch einfügen", [stage]); Divider(); Button("Löschen …") { deleting = stage } }
                    }
                }.padding(gap).frame(maxWidth: .infinity)
            }
        }.background(Color(nsColor: .underPageBackgroundColor))
    }
    private func list(_ tour: Tour) -> some View {
        List(selection: Binding(get: { chosen ?? tour.stages.first?.id }, set: { chosen = $0 })) {
            if tour.stages.count > 1 {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Übersichtskarte").fontWeight(.medium)
                    Text("Alle \(tour.stages.count) Etappen").font(.caption).foregroundStyle(.secondary)
                }.padding(.vertical, 3).tag(tour.id).contextMenu { bookMenu("Ins Fotobuch einfügen", [tour.id]) }
            }
            ForEach(tour.stages) { stage in
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text("Etappe \(stage.number)").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        Spacer()
                        if !Tour.fits(stage, tour.scale(stage, format), format) { Image(systemName: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor).font(.caption).help("Passt bei diesem Maßstab nicht ganz auf die Seite") }
                    }
                    Text(stage.title.isEmpty ? "Ohne Ortsnamen" : stage.title).fontWeight(.medium).lineLimit(2)
                    Text(StageMap.values(stage.facts).joined(separator: "  ")).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }.padding(.vertical, 3).tag(stage.id)
                    .contextMenu { bookMenu("Ins Fotobuch einfügen", [stage]); Divider(); Button("Löschen …") { deleting = stage } }
            }
        }.listStyle(.inset)
    }
    private func wholeDetails(_ tour: Tour) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            PanelHead("Übersichtskarte")
            Text("Sie zeigt alle Etappen zusammen und entsteht von selbst. Änderst du eine Etappe oder kommt eine dazu, ändert sie sich mit.").fixedSize(horizontal: false, vertical: true)
            Text("Im Infofeld stehen der Name der Tour und die Summen aller Etappen. Fehlt bei einer Etappe ein Wert, erscheint dafür keine Summe.").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            bookMenu("Diese Karte ins Fotobuch", [tour.id])
            Text("Dort kommt sie vor die erste Etappe. Das Infofeld lässt sich mit der Maus verschieben.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Spacer()
        }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
    }
    private func preview(_ map: StageMap) -> some View {
        GeometryReader { geo in
            let trim = map.format.trim, scale = max(0.2, min((geo.size.width - 40)/trim.width, (geo.size.height - 40)/trim.height))
            StagePhoto(map: map, scale: scale, store: store).frame(maxWidth: .infinity, maxHeight: .infinity)
        }.background(Color(nsColor: .underPageBackgroundColor))
    }
    private func details(_ tour: Tour, _ stage: Stage, _ map: StageMap) -> some View {
        func change(_ edit: @escaping (inout Stage) -> Void) { shelf.change(stage: stage.id, edit) }
        return ScrollView {
            VStack(alignment: .leading, spacing: 11) {
                PanelHead("Angaben im Infofeld")
                PanelRow("Etappe") {
                    Stepper(value: Binding(get: { stage.number }, set: { n in shelf.change(id) { t in if let i = t.stages.firstIndex(where: { $0.id == stage.id }) { t.stages[i].number = n; t.sort() } } }), in: 1...999) { Text("\(stage.number)").monospacedDigit() }
                }
                PanelRow("Datum") {
                    // Die Uhrzeit bleibt erhalten, sie ordnet mehrere Etappen am selben Tag.
                    if let date = stage.date { DatePicker("Datum", selection: Binding(get: { date }, set: { v in change { $0.date = v } }), displayedComponents: .date).labelsHidden().environment(\.locale, Locale(identifier: "de_DE")).accessibilityLabel("Datum der Etappe") }
                    else { Button("Eintragen") { change { $0.date = Calendar.current.startOfDay(for: tour.stages.compactMap(\.date).max() ?? Date()) } }.help("Diese Etappe hat noch kein Datum") }
                }.help("Steht ohne Jahr auf der Karte. Danach ordnet die App die Karte im Fotobuch auch vor die Fotos dieser Etappe ein.")
                PanelRow("Startort") { TextField("Startort", text: Binding(get: { stage.start }, set: { v in change { $0.start = v } })).textFieldStyle(.roundedBorder) }
                PanelRow("Zielort") { TextField("Zielort", text: Binding(get: { stage.goal }, set: { v in change { $0.goal = v } })).textFieldStyle(.roundedBorder) }
                FactField(title: "Strecke", unit: "km", value: stage.facts.meters, show: FactText.show(km:), read: FactText.number, set: { v in if let v { change { $0.facts.meters = v*1000 } } }, optional: false)
                FactField(title: "Hoch ↗\u{FE0E}", unit: "m", value: stage.facts.up, show: { StageFacts.whole($0) }, read: FactText.number, set: { v in change { $0.facts.up = v } })
                FactField(title: "Runter ↘\u{FE0E}", unit: "m", value: stage.facts.down, show: { StageFacts.whole($0) }, read: FactText.number, set: { v in change { $0.facts.down = v } })
                FactField(title: "Fahrzeit", unit: "h", value: stage.facts.seconds, show: FactText.show(time:), read: FactText.time, set: { v in change { $0.facts.seconds = v } })
                Text("Zeit als Stunden:Minuten, zum Beispiel 5:42. Leere Felder erscheinen nicht auf der Karte.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button(stage.komoot == nil ? "Werte aus der Datei" : "Werte von komoot") { change { $0.facts = $0.measured } }.disabled(stage.facts == stage.measured).help("Eigene Korrekturen bei km, Höhenmetern und Fahrzeit zurücknehmen")
                Text(stage.komoot == nil ? "Die Werte sind aus der GPX-Datei berechnet, die Fahrzeit ohne Pausen. komoot rechnet etwas anders. Vergleiche sie deshalb kurz und trage bei Bedarf die Zahlen von komoot ein." : "Die Werte stammen von komoot, die Fahrzeit ohne Pausen.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Divider()
                PanelHead("Karte")
                StageScale(stage: stage, common: tour.scale(format), format: format) { s in change { $0.scale = s } }
                if stage.scale != nil { Text("Diese Karte hat einen eigenen Maßstab. Er steht unten links auf der Karte.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                if !Tour.fits(stage, map.scale, format) { TooBig() }
                bookMenu("Diese Karte ins Fotobuch", [stage])
                Text("Dort lässt sich das Infofeld mit der Maus verschieben.").font(.caption).foregroundStyle(.secondary)
                Button("Etappe löschen …") { deleting = stage }
            }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
