import SwiftUI

enum PreviewMemory {
    static let images: NSCache<NSString, CGImage> = {
        let c=NSCache<NSString,CGImage>(); c.totalCostLimit=128*1024*1024; return c
    }()
    static func key(_ url:URL,_ pixels:Int,_ edit:String="")->NSString {
        let v=try? url.resourceValues(forKeys:[.contentModificationDateKey,.fileSizeKey])
        return "\(url.path)|\(v?.contentModificationDate?.timeIntervalSince1970 ?? 0)|\(v?.fileSize ?? -1)|\(pixels)|\(edit)" as NSString
    }
    static func load(_ url:URL,pixels:Int,edit:PhotoEdit) async -> CGImage? {
        let key=key(url,pixels,edit.key)
        if let cached=images.object(forKey:key) { return cached }
        let value=await Loading.run(url,big:pixels>800) { preview(url,pixels:pixels).flatMap { Darkroom.render($0,edit) } }
        if let value { images.setObject(value,forKey:key,cost:value.bytesPerRow*value.height) }
        return value
    }
}
enum Guide: String, CaseIterable { case off = "Aus", gold = "Goldener Schnitt", diag = "Diagonalen", both = "Beides" }
struct Photograph: View {
    let url: URL
    let pixels: Int
    let guide: Guide
    let turns: Int
    var zoom: Double = 1
    var places = false
    var backdrop = Color(nsColor:.underPageBackgroundColor)
    @ObservedObject private var edits = EditStore.shared
    @State private var bitmap: CGImage?
    @State private var failed = false
    var body: some View {
        GeometryReader { geo in
            ZStack {
                backdrop
                if let bitmap {
                    let sideways = turns % 2 != 0
                    let scale = min(geo.size.width / CGFloat(sideways ? bitmap.height : bitmap.width), geo.size.height / CGFloat(sideways ? bitmap.width : bitmap.height)) * zoom
                    let picture = Image(decorative: bitmap, scale: 1)
                        .resizable()
                        .overlay {
                            // Nur zeichnen, wenn Hilfslinien an sind. Eine Zeichenfläche je Bild kostet viel Grafikspeicher.
                            if guide != .off {
                                Canvas { context, size in
                                    func draw(_ segments: [Seg], _ color: Color) {
                                        var path = Path()
                                        for seg in segments { path.move(to: seg.a); path.addLine(to: seg.b) }
                                        context.stroke(path, with: .color(color), lineWidth: 1.3)
                                    }
                                    if guide == .diag || guide == .both { draw(harmonicLines(size.width,size.height), .white.opacity(0.82)) }
                                    if guide == .gold || guide == .both { draw(goldenLines(size.width,size.height), .yellow) }
                                }
                            }
                        }
                        .overlay { if places { PlaceLabel(url:url,long:Double(max(bitmap.width,bitmap.height))*scale) } }
                        .frame(width: CGFloat(bitmap.width)*scale, height: CGFloat(bitmap.height)*scale)
                        .rotationEffect(.degrees(Double(turns)*90))
                        .frame(width:max(geo.size.width,CGFloat(sideways ? bitmap.height : bitmap.width)*scale),height:max(geo.size.height,CGFloat(sideways ? bitmap.width : bitmap.height)*scale))
                    if zoom > 1 { ScrollView([.vertical, .horizontal]) { picture } } else { picture }
                } else { Image(systemName: failed ? "photo.badge.exclamationmark" : "photo").foregroundStyle(failed ? .secondary : .tertiary).accessibilityLabel(failed ? "Foto nicht lesbar" : "Foto wird geladen") }
            }
        }.task(id: "\(url.path)|\(pixels)|\(edits[url].key)") {
            let edit=edits[url], mark=edit.key
            let key=PreviewMemory.key(url,pixels,mark)
            if let cached=PreviewMemory.images.object(forKey:key) { bitmap=cached; failed=false; return }
            bitmap = pixels>800 ? PreviewMemory.images.object(forKey:PreviewMemory.key(url,800,mark)) : nil
            failed = false
            let value = await PreviewMemory.load(url,pixels:pixels,edit:edit)
            if !Task.isCancelled { if let value { bitmap=value }; failed = bitmap == nil }
        }
    }
}

struct PencilCircle: Shape {
    func path(in r: CGRect) -> Path {
        func p(_ x: CGFloat,_ y: CGFloat) -> CGPoint { CGPoint(x:r.width*x,y:r.height*y) }
        var path=Path()
        path.move(to:p(0.82,0.10))
        path.addCurve(to:p(0.03,0.48),control1:p(0.53,-0.05),control2:p(0.08,0.01))
        path.addCurve(to:p(0.52,0.96),control1:p(-0.02,0.80),control2:p(0.18,0.98))
        path.addCurve(to:p(0.97,0.48),control1:p(0.83,0.96),control2:p(0.97,0.77))
        path.addCurve(to:p(0.75,0.07),control1:p(0.99,0.28),control2:p(0.87,0.12))
        return path
    }
}
enum Order: String, CaseIterable { case local = "Komposition", ai = "KI-Bewertung", name = "Dateiname", date = "Aufnahmedatum" }

/// Blendet den Titel des Fensters aus, wenn die Ansicht ihn selbst in ihre Leiste schreibt. Das Fenster behält seinen Namen.
struct OwnTitle: ViewModifier {
    let on: Bool
    @ViewBuilder func body(content: Content) -> some View {
        if #available(macOS 26,*) { content.toolbar(removing:on ? .title : nil) } else { content }
    }
}

struct Workspace: View {
    @StateObject private var library = Library()
    @StateObject private var reviews = Reviews()
    @StateObject private var dates = CaptureDates()
    @StateObject private var search = PhotoSearch()
    @StateObject private var editor = EditSession()
    @ObservedObject private var edits = EditStore.shared
    @State private var datePanel = false
    @StateObject private var sense = PhotoSense()
    @State private var seriesPanel = false
    /// Das kleine Fenster am Schritt „Bewerten“ ist offen.
    @State private var rating = false
    @StateObject private var sources = Sources()
    @ObservedObject private var projects = Projects.shared
    /// Das aufgeklappte Projekt, siehe `ProjectGroup.key`.
    @AppStorage("openProject") private var openGroup = ProjectGroup.loose.key
    @State private var newProject = false
    @State private var sortingProjects = false
    @State private var removingProject: Project?
    @State private var farewell: ProjectFarewell?
    @State private var knownItems: Set<ProjectItem>?
    @AppStorage("tileWidth") private var tileWidth = 205.0
    /// Gilt für die Anzeige und für den Export, damit die Kopien aussehen wie die Bilder in der App.
    @AppStorage(ExportOptions.key) private var showPlaces = false
    @ObservedObject private var placeNames = PlaceNames.shared
    @AppStorage("showInfo") private var showInfo = true
    @State private var section = PhotoSection.all
    @State private var guide = Guide.off
    @State private var order = Order.local
    @State private var detail: URL?
    @State private var gridWidth:CGFloat=920
    @State private var hovered: URL?
    @State private var dragged: URL?
    @State private var dragPoint = CGPoint.zero
    @State private var frames = CardFrames()
    @GestureState private var dragging = false
    @State private var rotations = [URL:Int]()
    @State private var zoom = 1.0
    @State private var comparing = false
    @State private var online = false
    @State private var provider=Provider.openAI
    @State private var pending: Provider?
    @State private var scope="Auswahl"
    @State private var requested = [URL]()
    private var confirming: Bool { sheetOpen || editor.active || design.active || tour != nil || wall }
    /// Ein Fenster liegt gerade über der Ansicht.
    var sheetOpen: Bool { pasting != nil || digital != nil || pending != nil || newBook != nil || sourcePanel || renaming != nil || cleanup != nil || deleting != nil || variantPanel || photosPanel || datePanel || seriesPanel || newTour || komoot != nil || newProject || sortingProjects || bookTips || finished != nil || noting != nil || help }
    @State private var variants=[URL]()
    @State private var variantPanel=false
    @State private var photosPanel=false
    @StateObject private var exporter = ExportJob()
    @ObservedObject private var shelf = BookShelf.shared
    @StateObject private var design = BookDesign(shelf:.shared)
    private enum Renaming: Identifiable {
        case folder(String), book(UUID), tour(UUID), project(UUID)
        var id: String { switch self { case .folder(let path): return path; case .book(let id), .tour(let id), .project(let id): return id.uuidString } }
    }
    @State private var renaming: Renaming?
    @State private var cleanup: FolderCleanup?
    @State private var newBook: NewBook?
    /// Kurze Anleitung zum Gestalten; `tipsNext` wartet, bis das Fenster „Neues Fotobuch“ zu ist.
    @State private var bookTips = false
    /// Die Übersicht aller Fotobücher ist zu sehen.
    @State private var wall = false
    /// Das offene Buch kam aus der Übersicht, dorthin führt „Zurück“.
    @State private var fromWall = false
    @State private var tipsNext = false
    @State private var finished: FinishedBook?
    @State private var digital: DigitalFile?
    @State private var deleting: BookShelf.Info?
    // MARK: Karten
    @ObservedObject private var tours = TourShelf.shared
    /// Die geöffnete Tour; dann zeigt das Fenster ihre Etappen statt der Fotos.
    @State private var tour: UUID?
    @State private var newTour = false
    /// Fenster „Aus komoot laden“, wahlweise für eine noch leere Tour.
    private struct KomootRun: Identifiable { let id=UUID(); var into: UUID? }
    @State private var komoot: KomootRun?
    @State private var deletingTour: Tour?
    @State private var asksPropose = false
    @State private var noting: PhotoNoteRequest?
    @State private var asksExport = false
    @State private var checksBook = false
    @State private var notice: String?
    /// Alle ausgewählten Fotos, in die gleich eingesetzt wird. Davor kommt eine Nachfrage.
    @State private var pasting: PasteRequest?
    @State private var sourcePanel = false
    /// Nächster Schritt nach „Neue Fotos“, sobald das Fenster zu ist.
    @State private var photoSource: NewPhotosPanel.Source?
    @State private var photoName = ""
    @State private var sidebarShown = NavigationSplitViewVisibility.automatic
    @AppStorage("bookPageWidth") private var bookPageWidth = 300.0
    @State private var queued:SheetCommand?
    @State private var help = false
    @FocusState private var focused: Bool
    @State private var ordered = [URL]()
    @State private var bookOrder = true
    @State private var keepOrder = false
    @State private var cursor: URL?
    @State private var inverted = false
    var selection: Bool { section == .picks }
    /// Beim Suchen fehlen Fotos in der Anzeige, dann lässt sich die Reihenfolge nicht sinnvoll ändern.
    var manualSequence: Bool { selection && bookOrder && !search.active }
    var rejectedFiles: [URL] {
        let names=Set(library.rejected)
        return names.isEmpty ? [] : library.files.filter { names.contains($0.lastPathComponent) }
    }
    var items: [URL] { search.filter(sectionItems) }
    private var sectionItems: [URL] {
        switch section {
        case .all: return ordered
        case .rejected: return rejectedFiles
        case .picks: return bookOrder ? library.picks : ordered.filter { library.pickPositions[$0] != nil }
        }
    }
    func selectOrder(_ choice: Order) {
        if choice == .ai && (!online || reviews.values.isEmpty) { begin(provider); return }
        bookOrder=false
        if choice == .local && !library.useVision { setLocal(true); return }
        if choice == .date { dates.load(library.files) }
        order=choice; sortFiles()
        // Unter „Ausgewählt“ ist das Sortieren keine bloße Ansicht: Die Auswahl selbst bekommt diese Reihenfolge.
        keepOrder=selection && choice != .ai; applyOrder()
    }
    /// Beim Aufnahmedatum erst, wenn alle Daten gelesen sind.
    func applyOrder() {
        guard keepOrder, !library.busy, !(order == .date && dates.loading) else { return }
        keepOrder=false; library.sortPicks(like:ordered); bookOrder=true
        notice="Auswahl sortiert: \(order.rawValue). So kommt sie auch in ein neues Fotobuch. Mit ⌥⌘A holst du die alte Reihenfolge zurück."
        refocus()
    }
    /// Die Auswahl, wie sie gerade zu sehen ist.
    var pickSequence: [URL] { selection && !bookOrder ? ordered.filter { library.pickPositions[$0] != nil } : library.picks }
    func sortFiles() {
        let files=library.visibleFiles
        guard order != .name else { ordered=files; return }
        guard order != .date else { ordered=sortedByDate(files,dates.values); return }
        // catalog() already established natural filename order; keep it for ties.
        ordered=files.enumerated().sorted {
            let a=score($0.element) ?? -1, b=score($1.element) ?? -1
            return a == b ? $0.offset < $1.offset : a>b
        }.map(\.element)
    }
    func score(_ u: URL) -> Int? { order == .ai ? reviews.values[u]?.score : library.scores[u.lastPathComponent] }
    /// Setzt die Ansicht zurück, bevor ein anderer Ordner oder keiner mehr zu sehen ist.
    private func resetView() {
        design.close(); tour=nil; wall=false; online=false
        search.text=""; variants=[]; comparing=false; reviews.load([]); ordered=[]; cursor=nil; detail=nil; hovered=nil; section = .all; rotations=[:]; order = .local; keepOrder=false
    }
    func closeFolder() {
        resetView(); library.close(); order = .name
        UserDefaults.standard.removeObject(forKey:"lastImageFolder")
        refocus()
    }
    func open(_ url: URL) {
        let path=url.standardizedFileURL.path
        if !sources.paths.contains(path), let home=homeGroup.project { projects.assign(.folder(path),to:home) }
        resetView()
        do { try edits.load(url) } catch { library.error="Die gespeicherten Bearbeitungen dieses Ordners sind nicht lesbar. Neue Bearbeitungen werden deshalb nicht gespeichert.\n\n"+error.localizedDescription }
        library.open(url); order=library.useVision ? .local : .name
        sources.add(url)
        let group=projects.group(of:.folder(path)).key
        openGroup=group
        var last=UserDefaults.standard.dictionary(forKey:"projectFolders") as? [String:String] ?? [:]
        last[group]=path; UserDefaults.standard.set(last,forKey:"projectFolders")
        shelf.migrate(url,captions:showPlaces)
        refocus()
    }
    func openFolder(_ url: URL) {
        placeNames.reset()
        UserDefaults.standard.set(url.path,forKey:"lastImageFolder"); open(url)
    }
    /// Gibt neu geholten Fotos den Namen aus dem Fenster „Neue Fotos“.
    func namePhotos(_ url:URL) {
        if !photoName.isEmpty { sources.rename(url.standardizedFileURL.path,photoName) }
        photoName=""
    }
    func choose() {
        let p=NSOpenPanel(); p.canChooseFiles=false; p.canChooseDirectories=true
        p.allowsMultipleSelection=true; p.prompt="Fotoordner öffnen"
        p.message="Mehrere Ordner wählst du mit gedrückter ⌘-Taste."
        if p.runModal() == .OK { addFolders(p.urls) }
    }
    /// Nimmt gewählte Ordner in das aufgeklappte Projekt auf und öffnet den ersten neuen. Was schon zu einem anderen Projekt gehört, bleibt dort.
    func addFolders(_ urls:[URL]) {
        guard urls.count > 1 else { if let u=urls.first { openFolder(u); namePhotos(u) }; return }
        photoName=""
        let home=homeGroup.project, fresh=urls.filter { !sources.paths.contains($0.standardizedFileURL.path) }
        for u in fresh {
            if let home { projects.assign(.folder(u.standardizedFileURL.path),to:home) }
            sources.add(u); shelf.migrate(u,captions:showPlaces)
        }
        openFolder(fresh.first ?? urls[0])
        let known=urls.count-fresh.count
        notice=fresh.isEmpty ? "Alle gewählten Ordner sind schon in der Liste"
            : (fresh.count == 1 ? "1 Fotoordner" : "\(fresh.count) Fotoordner")+" hinzugefügt"+(known > 0 ? ", \(known) schon vorhanden" : "")
    }
    /// Klicks in Seitenleiste und Menüs nehmen dem Bildbereich den Fokus; danach sollen die Tasten wieder dort wirken.
    func refocus() {
        focused=true
        DispatchQueue.main.async { focused=true }
    }
    static func freeURL(_ wanted:URL) -> URL {
        var url=wanted, n=2
        while FileManager.default.fileExists(atPath:url.path) {
            url=wanted.deletingLastPathComponent().appendingPathComponent(wanted.lastPathComponent+" (\(n))",isDirectory:true)
            n+=1
        }
        return url
    }
    /// Fragt nach Ort und Namen des neuen Ordners. Liefert nil, wenn abgebrochen wurde.
    func chooseTarget(title:String,message:String,name:String,source:URL,options:NSView?=nil) -> URL? {
        let remembered=UserDefaults.standard.string(forKey:"exportParent").flatMap { FileManager.default.fileExists(atPath:$0) ? URL(fileURLWithPath:$0,isDirectory:true) : nil }
        let parent=remembered ?? source
        let panel=NSSavePanel()
        panel.title=title; panel.message=message
        panel.nameFieldLabel="Neuer Ordner:"
        panel.prompt="Exportieren"
        panel.canCreateDirectories=true
        panel.directoryURL=parent
        panel.nameFieldStringValue=Self.freeURL(parent.appendingPathComponent(name,isDirectory:true)).lastPathComponent
        if let options { options.frame.size=options.fittingSize; panel.accessoryView=options }
        guard panel.runModal() == .OK, let chosen=panel.url else { refocus(); return nil }
        UserDefaults.standard.set(chosen.deletingLastPathComponent().path,forKey:"exportParent")
        return chosen
    }
    func export() {
        guard !exporter.running, !library.picks.isEmpty, let source=library.folder else { return }
        let photos=library.picks, best=library.best, bookID=library.bookID
        let changes=Dictionary(uniqueKeysWithValues:Set(photos).filter(edits.isEdited).map { ($0,edits[$0]) })
        let message=(photos.count==1 ? "Ein Foto wird" : "\(photos.count) Fotos werden")+" in deiner Reihenfolge in einen neuen Ordner kopiert und nummeriert."
        guard let chosen=chooseTarget(title:"Auswahl exportieren",message:message,name:"Fotobuch-Auswahl",source:source,options:NSHostingView(rootView:ExportOptions())) else { return }
        let places=UserDefaults.standard.bool(forKey:ExportOptions.key)
        Task {
            defer { refocus() }
            do {
                // Vorhandene Ordner werden nie ersetzt, der neue bekommt dann eine Nummer.
                let destination=Self.freeURL(chosen)
                guard try await exporter.run(photos,to:destination,best:best,edits:changes,places:places ? .shared : nil) else { return }
                library.rememberExport(destination,from:source,bookID:bookID)
                NSWorkspace.shared.open(destination)
                if places && exporter.named==0 { library.error="Der Export ist fertig, aber zu keinem der Fotos ließ sich ein Ort finden. Deshalb stehen keine Ortsnamen dabei." }
            } catch { library.error=error.localizedDescription }
        }
    }
    func pinCursor(_ u:URL?) { cursor=u }
    func inspect(_ u: URL?) {
        pinCursor(u ?? detail); if u==nil { comparing=false }; zoom=1; detail=u; focused=true
    }
    var columns:Int { max(1,Int((max(gridWidth-32,0)+12)/(CGFloat(tileWidth)+12))) }
    func navigate(_ key: KeyEquivalent,_ u:URL) {
        let all=items
        guard let i=all.firstIndex(of:u) else { return }
        let next:Int
        switch key {
        case .downArrow: guard (i/columns+1)*columns<all.count else { return }; next=min(i+columns,all.count-1)
        case .upArrow: guard i>=columns else { return }; next=i-columns
        case .leftArrow: next=i-1
        default: next=i+1
        }
        guard all.indices.contains(next) else { return }
        if detail != nil { inspect(all[next]) } else { pinCursor(all[next]) }
    }
    func discard(_ u:URL) {
        let all=items
        guard let i=all.firstIndex(of:u) else { return }
        if reviews.running { reviews.stop() }
        library.reject(u); sortFiles()
        let next=items.isEmpty ? nil : items[min(i,items.count-1)]
        if detail != nil { inspect(next) }; pinCursor(next); focused=true
    }
    func gold() {
        switch guide { case .diag: guide = .both; case .both: guide = .diag; case .gold: guide = .off; case .off: guide = .gold }
    }
    func diagonal() {
        switch guide { case .gold: guide = .both; case .both: guide = .gold; case .diag: guide = .off; case .off: guide = .diag }
    }
    func step(_ delta: Int) {
        let all=items
        guard let u=detail, let i=all.firstIndex(of:u),all.indices.contains(i+delta) else { return }
        inspect(all[i+delta])
    }
    func restore(_ u:URL) {
        let all=items, i=all.firstIndex(of:u) ?? 0
        library.restore(u); sortFiles()
        let next=items.isEmpty ? nil : items[min(i,items.count-1)]
        if detail != nil { inspect(next) }
        pinCursor(next); refocus()
    }
    func toggle(_ u: URL) {
        let all=items
        library.toggle(u)
        if selection && !(library.pickPositions[u] != nil) {
            if detail == u, let i=all.firstIndex(of:u) { let rest=items; inspect(rest.isEmpty ? nil : rest[min(i,rest.count-1)]) }
            if hovered == u { hovered=nil }
        }
    }
    /// Sortiert mehrere Fotos aus. Das Fenster bleibt offen, damit danach die übrigen in die Auswahl können.
    func discardAll(_ photos:[URL]) {
        for u in photos { library.reject(u) }
        sortFiles()
        if let cursor, !items.contains(cursor) { pinCursor(items.first) }
        notice=(photos.count == 1 ? "1 Foto" : "\(photos.count) Fotos")+" aussortiert. Unter „Aussortiert“ holst du sie zurück."
    }
    /// Schon gewählte Bilder behalten ihre Reihenfolge, die übrigen kommen in der angezeigten Sortierung dahinter.
    func pickAll() { add(search.filter(ordered)) }
    func add(_ photos:[URL]) {
        library.replacePicks(library.picks+photos.filter { library.pickPositions[$0] == nil },best:library.best)
        refocus()
    }
    func changePicks(_ change:()->Void) {
        let current=target
        change()
        if let current, !items.contains(current) { if detail != nil { inspect(nil) }; pinCursor(items.first) }
        refocus()
    }
    func rotate(_ u: URL) { rotations[u]=((rotations[u] ?? 0)+1)%4 }
    func adjust(_ d: Double) {
        if detail != nil { zoom=min(4,max(1,zoom+d*0.5)) }
        else { tileWidth=min(380,max(100,tileWidth+d*25)) }
    }
    /// Schiebt das gezogene Bild sofort an die Stelle, über der die Maus steht.
    func drag(_ u:URL,to point:CGPoint,_ reader:ScrollViewProxy) {
        if dragged != u { dragged=u; cursor=u }
        dragPoint=point
        guard let target=library.picks.first(where:{ frames.rects[$0]?.contains(point) == true }), target != u,
              let from=library.picks.firstIndex(of:u), let to=library.picks.firstIndex(of:target) else { return }
        var picks=library.picks
        picks.insert(picks.remove(at:from),at:to)
        withAnimation(.snappy(duration:0.2)) { library.picks=picks }
        reader.scrollTo(target)
    }
    func move(_ u: URL,_ d: Int) {
        guard let i=library.picks.firstIndex(of:u),library.picks.indices.contains(i+d) else { return }
        withAnimation(.snappy(duration:0.2)) { library.picks.swapAt(i,i+d) }
        library.save()
    }
    func enabled(_ cmd:SheetCommand)->Bool { enabled(cmd,target) }
    func enabled(_ cmd:SheetCommand,_ target:URL?)->Bool {
        // Aussortierte Bilder lassen sich nur ansehen und zurückholen.
        let editable=target != nil && section != .rejected
        switch cmd {
        case .book: return true
        case .markVariant: return editable && target.map { !library.protectedNames.contains($0.lastPathComponent) } ?? false
        case .compareVariants: return library.allowed(variants).count >= 2
        case .pick,.pickNext,.best,.discard,.protect,.edit: return editable
        case .copyEdits: return target.map(edits.isEdited) ?? false
        case .pasteEdits: return editable && edits.clipboard != nil
        case .pasteAll: return edits.clipboard != nil && library.picks.count > 1
        case .pasteUndo: return edits.lastPaste(library.folder) != nil
        case .preview,.rotate,.left,.right,.up,.down: return target != nil
        case .pickAll: return section != .rejected && search.filter(ordered).contains { library.pickPositions[$0] == nil }
        case .pickNone: return !library.picks.isEmpty
        case .pickUndo: return library.canRestorePicks
        case .compare: return editable && library.best != nil && target != library.best
        case .restore: return section == .rejected ? target != nil : !library.rejected.isEmpty
        case .export: return !library.picks.isEmpty && !exporter.running
        case .finder: return library.exportFolder != nil
        case .manual,.vision,.openAI,.lm,.claude: return library.folder != nil && !reviews.running
        case .pickDates,.series: return section != .rejected && !ordered.isEmpty
        case .places,.rank,.name,.dateOrder,.selection,.allPhotos,.pickedPhotos,.rejectedPhotos: return library.folder != nil
        default: return true
        }
    }
    func run(_ cmd:SheetCommand) {
        guard enabled(cmd) else { return }
        let u=target
        switch cmd {
        case .book: newBook=freshBook()
        case .compareVariants: variantPanel=true
        case .markVariant:
            if let u {
                if variants.contains(u) { variants.removeAll { $0==u } }
                else { variants.append(u) }
            }
        case .preview: inspect(detail == nil ? u : nil)
        case .left,.right,.up,.down:
            if let u { navigate(cmd == .left ? .leftArrow : cmd == .right ? .rightArrow : cmd == .up ? .upArrow : .downArrow,u) }
        case .folder: photoName=""; choose()
        case .photosApp: photoName=""; photosPanel=true
        case .manual: setLocal(false)
        case .vision: setLocal(true)
        case .lm: begin(.local)
        case .openAI: begin(.openAI)
        case .claude: begin(.claude)
        case .name: selectOrder(.name)
        case .rank: selectOrder(online ? .ai : .local)
        case .places: showPlaces.toggle(); placeNames.reset()
        case .golden: gold()
        case .diagonal: diagonal()
        case .invert: inverted.toggle()
        case .discard: if let u { discard(u) }
        case .restore:
            if section == .rejected { if let u { restore(u) } }
            else if let u=library.restoreLast() { sortFiles(); if !selection { pinCursor(u) } }
        case .info: showInfo.toggle()
        case .export: export()
        case .finder: if let u=library.exportFolder { NSWorkspace.shared.open(u) }
        case .selection: show(selection ? .all : .picks)
        case .allPhotos: show(.all)
        case .pickedPhotos: show(.picks)
        case .rejectedPhotos: show(.rejected)
        case .compare: if let u { inspect(u); comparing.toggle() }
        case .protect: if let u { toggleProtection(u) }
        case .best: if let u { library.bestShot(u) }
        case .edit: if let u { startEditing(u) }
        case .copyEdits: if let u { copyEdits(u) }
        case .pasteEdits: if let u { pasteEdits([u]) }
        case .pasteAll: askPaste()
        case .pasteUndo: undoPaste()
        case .pickAll: pickAll()
        case .pickDates: dates.load(library.files); datePanel=true
        case .series: seriesPanel=true
        case .dateOrder: selectOrder(.date)
        case .pickNone: changePicks { library.replacePicks([],best:nil) }; notice="Auswahl aufgehoben. Mit ⌥⌘A holst du sie zurück."
        case .pickUndo: changePicks { library.restorePicks() }
        case .pick: if let u { toggle(u) }
        case .pickNext:
            if let u {
                if library.pickPositions[u] == nil { library.toggle(u) }
                navigate(.rightArrow,u)
            }
        case .rotate: if let u { rotate(u) }
        case .enlarge: adjust(1)
        case .reduce: adjust(-1)
        }
    }
    func show(_ next:PhotoSection) {
        design.close(); tour=nil; wall=false
        let previous=target
        if detail != nil { inspect(nil) }
        section=next
        bookOrder=true
        pinCursor(previous.flatMap { items.contains($0) ? $0 : nil } ?? items.first)
        refocus()
    }
    func openCommands() {
        guard !confirming else { return }
        pinCursor(target); help=true
    }
    func handle(_ key: KeyPress) -> KeyPress.Result {
        if editor.active { return editKey(key) }
        if design.active { return designKey(key) }
        if wall { return .ignored }
        if tour != nil { return .ignored }
        if key.modifiers.contains(.option), !key.modifiers.contains(.command), manualSequence, detail==nil, !confirming, !help, let u=target {
            if key.key == .leftArrow { later { move(u,-1);pinCursor(u) };return .handled }
            if key.key == .rightArrow { later { move(u,1);pinCursor(u) };return .handled }
        }
        if key.modifiers.intersection([.command,.control,.option,.shift]) == .command, key.characters.lowercased()=="a", !confirming, !help {
            later { run(.pickAll) };return .handled
        }
        if key.modifiers.intersection([.command,.control,.option,.shift]) == .command, key.characters.lowercased()=="z", !confirming, !help, enabled(.pasteUndo) {
            later { run(.pasteUndo) };return .handled
        }
        guard key.modifiers.intersection([.command,.control,.option]).isEmpty, !confirming, !help else { return .ignored }
        let cmd:SheetCommand?
        switch key.key {
        case .space: cmd = .preview
        case .return: cmd = .edit
        case .escape: guard detail != nil else { return .ignored }; inspect(nil);return .handled
        case .rightArrow: cmd = .right
        case .leftArrow: cmd = .left
        case .upArrow: cmd = .up
        case .downArrow: cmd = .down
        default:
            if key.characters=="?" { openCommands();return .handled }
            cmd=SheetCommand(rawValue:key.characters=="=" ? "+" : key.characters.lowercased())
        }
        guard let cmd, enabled(cmd) else { return .ignored };later { run(cmd) };return .handled
    }
    // MARK: Fotobuch
    func bookPaths(_ photos:[URL]) -> [String] { photos.map { $0.standardizedFileURL.path } }
    func openBook(_ id:UUID) {
        guard design.id != id, !editor.active else { return }
        let back=wall
        reveal(.book(id))
        if detail != nil { inspect(nil) }
        design.close(); tour=nil; wall=false; fromWall=back
        // Bearbeitungen auch für Bilder aus Ordnern laden, die gerade nicht offen sind.
        do {
            for folder in Set(((try? shelf.read(id))?.album ?? []).map { BookPhoto.url($0).deletingLastPathComponent() }) { try edits.prepare(folder) }
        } catch { library.error="Die Bearbeitungen einiger Fotos sind nicht lesbar. Im Fotobuch erscheinen diese Fotos unbearbeitet.\n\n"+error.localizedDescription }
        design.openTour=openTour
        design.askNote={ noting=$0 }
        design.leaveField={ refocus() }
        design.askCleanup={ askBookCleanup() }
        design.covers=true
        design.open(id) { edits[$0] }
        refocus()
    }
    func addToBook(_ photos:[URL],_ id:UUID) {
        let paths=bookPaths(photos), name=shelf.books.first { $0.id == id }?.name ?? ""
        // Ein offenes Buch ohne Inhalt bekommt gleich Seiten, statt leer zu bleiben.
        if design.id == id, design.picks.isEmpty, design.book.pages.isEmpty, !design.loading, !paths.isEmpty { fillBook(paths); return }
        guard !paths.isEmpty, let added=design.id == id ? design.add(paths,edits:{ edits[$0] }) : shelf.add(paths,to:id) else { return }
        let known=paths.count-added
        notice=added == 0 ? (known == 1 ? "Das Foto ist schon in „\(name)“" : "Alle Fotos sind schon in „\(name)“")
            : (added == 1 ? "1 Foto" : "\(added) Fotos")+" zu „\(name)“ hinzugefügt"+(known > 0 ? ", \(known) schon vorhanden" : "")
        refocus()
    }
    /// Vorschlag für den Namen: das Projekt, sonst der Ordner. Gibt es schon ein Buch so, bleibt das Feld leer.
    var bookTitle: String {
        let name=homeGroup.project.flatMap { projects[$0]?.name } ?? currentPath.map(sources.name) ?? ""
        return shelf.books.contains { $0.name == name } ? "" : name
    }
    /// Ohne Auswahl bietet das Fenster alle Fotos des Ordners an.
    func freshBook() -> NewBook {
        let all=library.picks.isEmpty
        return NewBook(photos:bookPaths(all ? ordered : pickSequence),open:true,name:bookTitle,all:all)
    }
    /// Womit sich ein leeres Buch auf einen Klick füllen lässt.
    var bookOffers: [BookOffer] {
        var offers=[BookOffer](), all=bookPaths(ordered)
        if !library.picks.isEmpty { offers.append(BookOffer(title:library.picks.count == 1 ? "Ausgewähltes Foto einfügen" : "\(library.picks.count) ausgewählte Fotos einfügen",photos:bookPaths(library.picks))) }
        if library.picks.count == all.count { all=[] }
        if !all.isEmpty { offers.append(BookOffer(title:all.count == 1 ? "Das Foto aus dem Ordner einfügen" : "Alle \(all.count) Fotos des Ordners einfügen",photos:all)) }
        return offers
    }
    /// Füllt das offene, noch leere Buch und verteilt die Fotos gleich auf Seiten.
    func fillBook(_ photos:[String]) {
        guard let id=design.id else { return }
        let back=fromWall
        design.close()
        _ = shelf.add(photos,to:id)
        openBook(id); fromWall=back
    }
    func createBook(_ request:NewBook,_ name:String,_ format:String,_ photos:[String],_ pages:Int?) {
        newBook=nil
        guard let id=shelf.create(name,photos:photos,format:format,captions:showPlaces,pages:pages) else { return }
        // Die Anleitung kommt einmal, beim ersten Buch überhaupt.
        if !UserDefaults.standard.bool(forKey:BookTips.seenKey) {
            if shelf.books.count > 1 { UserDefaults.standard.set(true,forKey:BookTips.seenKey) } else if request.open { tipsNext=true }
        }
        if request.open { openBook(id) } else { notice="Fotobuch „\(name)“ angelegt" }
    }
    /// Untermenü wie „Zu Album hinzufügen“ in der Fotos-App.
    func bookMenu(_ title:String,_ photos:[URL]) -> some View {
        Menu(title) {
            ForEach(nearBooks) { book in Button(book.name) { addToBook(photos,book.id) } }
            if !shelf.books.isEmpty { Divider() }
            Button("Neues Fotobuch …") { newBook=NewBook(photos:bookPaths(photos),open:false,name:bookTitle) }
        }
    }
    // MARK: Übersicht der Fotobücher
    func openWall() {
        guard !editor.active else { return }
        if detail != nil { inspect(nil) }
        design.close(); tour=nil; wall=true
        refocus()
    }
    /// Ein Abschnitt je Projekt, in der Reihenfolge der Seitenleiste.
    var wallParts: [BookWall<AnyView>.Part] {
        var parts=projects.all.map { p in BookWall<AnyView>.Part(id:p.id.uuidString,title:p.name,books:shelf.books.filter { projects.group(of:.book($0.id)) == .project(p.id) }) }
        parts.append(.init(id:ProjectGroup.loose.key,title:projects.all.isEmpty ? "" : "Ohne Projekt",books:shelf.books.filter { projects.group(of:.book($0.id)) == .loose }))
        return parts.filter { !$0.books.isEmpty }
    }
    @ViewBuilder var wallView: some View {
        if shelf.books.isEmpty {
            ContentUnavailableView {
                Label("Noch keine Fotobücher",systemImage:"books.vertical")
            } description:{ Text("Hier stehen deine Fotobücher mit ihrem Cover.") } actions:{ Button("Neues Fotobuch …") { newBook=freshBook() }.buttonStyle(.borderedProminent).controlSize(.large) }
        } else { BookWall(shelf:shelf,parts:wallParts,open:openBook) { AnyView(bookRowMenu($0)) } }
    }
    @ToolbarContentBuilder var wallItems: some ToolbarContent {
        ToolbarItem(placement:.primaryAction) {
            Button { newBook=freshBook() } label:{ Label("Neues Fotobuch …",systemImage:"plus").labelStyle(.titleAndIcon) }.help("Ein neues Fotobuch anlegen")
        }
    }
    // MARK: Karten
    func openTour(_ id:UUID) {
        guard tour != id, !editor.active else { return }
        reveal(.tour(id))
        if detail != nil { inspect(nil) }
        design.close(); wall=false; tour=id
    }
    func addMaps(_ stages:[UUID],_ id:UUID) {
        // Erst sichern, dann das Buch öffnen und die Karten vor ihre Etappen setzen.
        let known=Set(((try? shelf.read(id))?.pages ?? []).compactMap { $0.map?.stage })
        guard shelf.add(maps:stages,to:id) != nil else { return }
        openBook(id)
        design.sortMaps(show:stages.first,fresh:Set(stages).subtracting(known)) { notice=$0 }
    }
    /// Wenn alle Fotos des Buchs in der jetzigen Auswahl vorkommen, dort aber anders geordnet sind.
    var canFollowPicks: Bool {
        let mine=Set(design.picks), order=bookPaths(library.picks).filter(mine.contains)
        return !mine.isEmpty && order.count == design.picks.count && order != design.picks
    }
    /// Ein Häkchen zeigt Etappen, die schon im Buch sind.
    var mapMenu: some View {
        Menu {
            let used=Set(design.book.pages.compactMap { $0.map?.stage })
            ForEach(nearTours.filter { !$0.stages.isEmpty }) { t in
                Section(t.name) {
                    if t.stages.count > 1 { Button((used.contains(t.id) ? "✓ " : "")+"Übersichtskarte") { design.addMaps([t.id]) { notice=$0 } } }
                    ForEach(t.stages) { s in Button((used.contains(s.id) ? "✓ " : "")+s.menuTitle) { design.addMaps([s.id]) { notice=$0 } } }
                    let open=t.cards.filter { !used.contains($0) }
                    if open.count > 1 { Button("Alle \(open.count) fehlenden einfügen") { design.addMaps(open) { notice=$0 } } }
                }
            }
            if !used.isEmpty { Divider(); Button("Karten vor ihre Etappen einordnen") { design.sortMaps { notice=$0 } } }
            if tours.tours.allSatisfy({ $0.stages.isEmpty }) { Text("Lege zuerst links im Projekt über „Hinzufügen …“ eine Tour an.") }
        } label:{ Label("Karte",systemImage:"map").labelStyle(.titleAndIcon) }
            .disabled(design.loading || design.sorting).help("Karte einer Etappe als ganze Seite links vor den Fotos dieser Etappe einfügen")
    }
    @ToolbarContentBuilder var tourItems: some ToolbarContent {
        ToolbarItem(placement:.navigation) {
            Button { show(.picks) } label:{ Label("Karten schließen",systemImage:"chevron.left") }.help("Zurück zu den Fotos. Alles ist gespeichert.")
        }
    }
    /// Liefert eine Fehlermeldung oder nil.
    func renameFolder(_ path:String,_ name:String,inFinder:Bool) -> String? {
        guard inFinder else { sources.rename(path,name); return nil }
        return relocateFolder(path) { let target=try FolderRename.run($0,to:name,sources:sources,shelf:shelf,edits:edits); sources.rename(target.path,""); return target }
    }
    /// Fragt nach dem neuen Platz und verschiebt den Fotoordner samt allem, was die App dazu weiß.
    func moveFolder(_ path:String) {
        let folder=URL(fileURLWithPath:path,isDirectory:true), name=folder.lastPathComponent, panel=NSOpenPanel()
        panel.canChooseFiles=false; panel.canChooseDirectories=true; panel.canCreateDirectories=true
        panel.title="Ordner verschieben"; panel.prompt="Hierher verschieben"
        panel.message="Wohin soll der Ordner „\(name)“? Auswahl, Bearbeitungen und Fotobücher bleiben verbunden."
        panel.directoryURL=FileManager.default.urls(for:.picturesDirectory,in:.userDomainMask).first
        guard panel.runModal() == .OK, let place=panel.url else { refocus(); return }
        if let problem=relocateFolder(path,{ try FolderRename.move($0,into:place,sources:sources,shelf:shelf,edits:edits) }) { library.error=problem }
        else { notice="„\(name)“ liegt jetzt in „\(FileManager.default.displayName(atPath:place.path))“" }
        refocus()
    }
    /// Zeigt die Fotos des Ordners, die in keinem Fotobuch stehen.
    func askCleanup(_ path:String) {
        guard !exporter.running, !reviews.running else { library.error="Warte bitte, bis Export oder Bewertung fertig ist."; return }
        // Der letzte Stand des offenen Buchs muss gespeichert sein, bevor gezählt wird.
        let open=design.id.map { ($0,design.book) }
        design.close()
        if let (id,book)=open, (try? shelf.read(id)) != book { library.error="Das offene Fotobuch ließ sich nicht speichern. Deshalb wird nichts gelöscht."; return }
        do { cleanup=try FolderCleanup.find(URL(fileURLWithPath:path,isDirectory:true),shelf:shelf,edits:edits) } catch { library.error=error.localizedDescription }
    }
    /// Dasselbe für die nicht platzierten Fotos des offenen Buchs. Es bleibt dabei offen.
    func askBookCleanup() {
        guard let id=design.id, !design.loading else { return }
        guard !exporter.running, !reviews.running else { library.error="Warte bitte, bis Export oder Bewertung fertig ist."; return }
        design.flush()
        guard (try? shelf.read(id)) == design.book else { library.error="Das offene Fotobuch ließ sich nicht speichern. Deshalb wird nichts gelöscht."; return }
        do { cleanup=try FolderCleanup.find(book:id,shelf:shelf,edits:edits) } catch { library.error=error.localizedDescription }
    }
    func runCleanup(_ plan:FolderCleanup,_ chosen:Set<URL>) {
        cleanup=nil
        // Neu öffnen, damit „Rückgängig“ keine gelöschten Fotos zurückbringt.
        let book=design.id
        design.close()
        defer { if let book { openBook(book) } }
        do {
            let result=try FolderCleanup.run(plan,chosen,shelf:shelf)
            if result.gone>0 { notice=result.gone == 1 ? "1 Foto liegt jetzt im Papierkorb" : "\(result.gone) Fotos liegen jetzt im Papierkorb" }
            if let reason=result.failed { library.error="Nicht alle Fotos konnten in den Papierkorb gelegt werden.\n\n"+reason }
        } catch { library.error=error.localizedDescription }
        if let folder=library.folder, plan.folders.contains(where:{ $0.path == folder.standardizedFileURL.path }) { openFolder(folder) }
    }
    private func relocateFolder(_ path:String,_ work:(URL) throws -> URL) -> String? {
        guard !exporter.running, !reviews.running else { return "Warte bitte, bis Export oder Bewertung fertig ist." }
        let current=library.folder?.standardizedFileURL.path
        // Vorher sichern, damit das offene Buch mit umzieht.
        design.close()
        do {
            let target=try work(URL(fileURLWithPath:path,isDirectory:true))
            projects.relocate(path,target.path)
            if let current, let next=FolderRename.moved(current,path,target.path) { openFolder(URL(fileURLWithPath:next,isDirectory:true)) }
            return nil
        } catch { return error.localizedDescription }
    }
    func designKey(_ key:KeyPress)->KeyPress.Result {
        // Zoom beim Bearbeiten, mit und ohne ⌘. Beim Schreiben gelten nur die Tasten mit ⌘.
        let command=key.modifiers.intersection([.command,.control,.option]) == .command
        if design.leaf == nil, let zoom=design.magnify, command || (key.modifiers.intersection([.command,.control,.option]).isEmpty && !(NSApp.keyWindow?.firstResponder is NSText)) {
            switch key.characters {
            // Beim Wählen des Ausschnitts zoomen die Tasten das Foto, ganz fein.
            case "+": later { if design.framing { design.adjust { $0.zoomFinely(1) } } else { zoom(1.25,false) } };return .handled
            case "-": later { if design.framing { design.adjust { $0.zoomFinely(-1) } } else { zoom(0.8,false) } };return .handled
            case "0": later { zoom(nil,false) };return .handled
            default: break
            }
        }
        guard key.modifiers.intersection([.command,.control,.option]).isEmpty else { return .ignored }
        if design.leaf != nil {
            switch key.key {
            case .leftArrow: later { design.turn(-1) }
            case .rightArrow, .space: later { design.turn(1) }
            case .home: later { design.turn(to:0) }
            case .end: later { design.turn(to:.max) }
            case .escape: later { design.endPreview() }
            case "+": later { design.lens.step(1) }
            case "-": later { design.lens.step(-1) }
            case "0": later { design.lens = BookLens() }
            default: return .ignored
            }
            return .handled
        }
        // Beim Schreiben gehören alle Tasten dem Textfeld.
        if NSApp.keyWindow?.firstResponder is NSText { return .ignored }
        if let placing=design.placing {
            switch key.key {
            case .escape: later { design.placing=nil };return .handled
            case .return where design.canAddText: later { design.addText(placing.style) };return .handled
            default: break
            }
        }
        if design.words != nil {
            let step=key.modifiers.contains(.shift) ? 5.0 : 1.0
            switch key.key {
            case .leftArrow: later { design.nudge(-step,0) };return .handled
            case .rightArrow: later { design.nudge(step,0) };return .handled
            case .upArrow: later { design.nudge(0,-step) };return .handled
            case .downArrow: later { design.nudge(0,step) };return .handled
            case .return: later { design.write() };return .handled
            case .escape: later { design.text=nil };return .handled
            case .delete, .deleteForward: later { if let page=design.page, let text=design.text { design.deleteText(page,text) } };return .handled
            default: break
            }
        }
        switch key.key {
        case .space: later { design.startPreview() }
        case .leftArrow: later { design.step(-1) }
        case .rightArrow: later { design.step(1) }
        case .escape: later { if design.swapping != nil { design.swapping=nil } else if design.framing { design.framing=false } else { design.slot=nil } }
        default: return .ignored
        }
        return .handled
    }
    func exportBook(_ pages:ExportPages) {
        guard !exporter.running, design.active, !design.book.pages.isEmpty else { return }
        design.flush()
        let book=design.book
        guard let chosen=chooseTarget(title:"Fotobuch exportieren",message:pages.count == 1 ? "Eine JPG-Datei wird in einen neuen Ordner gespeichert." : "\(pages.count) JPG-Dateien werden in einen neuen Ordner gespeichert.",name:book.name.replacingOccurrences(of:"/",with:"-").replacingOccurrences(of:":",with:"-")+" – Seiten",source:library.folder ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures")) else { return }
        let maps=tours.maps(book), tables=tours.tables(book)
        let changes=Dictionary(uniqueKeysWithValues:book.printed.map(BookPhoto.url).filter(edits.isEdited).map { ($0,edits[$0]) })
        Task {
            defer { refocus() }
            do {
                let destination=Self.freeURL(chosen)
                guard try await exporter.run(book:book,to:destination,edits:changes,places:.shared,maps:maps,tables:tables,only:pages) else { return }
                // Nach dem ganzen Buch steht da, wie es weitergeht. Einzelne Seiten und Exporte neben einem offenen Fenster zeigen nur den Ordner.
                if pages == ExportPages(book), !sheetOpen, let format=BookFormat.find(book.format) { finished=FinishedBook(book,format,folder:destination) }
                else { NSWorkspace.shared.open(destination) }
            } catch { library.error=error.localizedDescription }
        }
    }
    /// Speichert das ganze Buch als PDF, das sich ohne die App ansehen lässt.
    func exportDigital() {
        guard !exporter.running, design.active, !design.book.pages.isEmpty else { return }
        design.flush()
        let book=design.book, panel=NSSavePanel()
        panel.title="Digitales Fotobuch sichern"; panel.message="Das ganze Buch wird als eine PDF-Datei gespeichert."
        panel.nameFieldLabel="Name:"; panel.prompt="Sichern"; panel.allowedContentTypes=[.pdf]; panel.canCreateDirectories=true
        panel.directoryURL=UserDefaults.standard.string(forKey:"exportParent").flatMap { FileManager.default.fileExists(atPath:$0) ? URL(fileURLWithPath:$0,isDirectory:true) : nil }
        panel.nameFieldStringValue=DigitalBook.name(book)
        guard panel.runModal() == .OK, let target=panel.url else { refocus(); return }
        UserDefaults.standard.set(target.deletingLastPathComponent().path,forKey:"exportParent")
        let maps=tours.maps(book), tables=tours.tables(book)
        let changes=Dictionary(uniqueKeysWithValues:book.printed.map(BookPhoto.url).filter(edits.isEdited).map { ($0,edits[$0]) })
        Task {
            defer { refocus() }
            do {
                guard try await exporter.run(digital:book,to:target,edits:changes,places:.shared,maps:maps,tables:tables) else { return }
                if sheetOpen { NSWorkspace.shared.activateFileViewerSelecting([target]) } else { digital=DigitalFile(name:book.name,url:target) }
            } catch { library.error=error.localizedDescription }
        }
    }
    private var bookCount:String { design.picks.count == 1 ? "1 Foto" : "\(design.picks.count) Fotos" }
    private var bookName: some View {
        VStack(alignment:.leading,spacing:0) {
            Text(design.book.name).font(.headline).lineLimit(1).truncationMode(.tail)
            Text(bookCount).font(.caption).foregroundStyle(.secondary)
        }.frame(maxWidth:180,alignment:.leading).fixedSize().padding(.horizontal,4).help(design.book.name).accessibilityElement(children:.combine)
    }
    /// Trennt Knöpfe, die nicht zusammengehören. Ältere Systeme zeichnen sie ohnehin einzeln.
    @ToolbarContentBuilder private var gap: some ToolbarContent {
        if #available(macOS 26,*) { ToolbarSpacer(.fixed,placement:.primaryAction) }
    }
    @ToolbarContentBuilder var designItems: some ToolbarContent { bookLeft; bookRight }
    @ToolbarContentBuilder private var bookLeft: some ToolbarContent {
        ToolbarItem(placement:.navigation) {
            Button { if fromWall { openWall() } else { show(.picks) } } label:{ Label("Fotobuch schließen",systemImage:"chevron.left") }.help(fromWall ? "Zurück zu allen Fotobüchern. Das Buch ist gespeichert." : "Zurück zu den Fotos. Das Buch ist gespeichert.")
        }
        // Links vom Rest steht, was Inhalt ins Buch bringt. Der Name steht davor, deshalb als eigener Text: Den Titel des Fensters setzt das System immer hinter die Knöpfe.
        if #available(macOS 26,*) { ToolbarItem(placement:.navigation) { bookName }.sharedBackgroundVisibility(.hidden) }
        // Die Karte steht dazwischen: Neben einem Menü zeichnet das System die anderen Knöpfe einzeln.
        ToolbarItemGroup(placement:.navigation) {
            Toggle(isOn:Binding(get:{ design.book.captions },set:{ design.setCaptions($0) })) { Label("Orte",systemImage:"mappin.and.ellipse").labelStyle(.titleAndIcon) }
                .disabled(design.loading).help("Ortsnamen zu allen Fotos schreiben. Einzelne schaltest du nach einem Doppelklick auf das Foto rechts um. Für die Namen gehen die Koordinaten der Fotos an Apple.")
            Toggle(isOn:Binding(get:{ design.book.dated == true },set:{ design.setDates($0) })) { Label("Datum",systemImage:"calendar").labelStyle(.titleAndIcon) }
                .disabled(design.loading).help("Aufnahmedatum zu allen Fotos schreiben. Deine eigenen Bildunterschriften bleiben stehen. Einzelne Fotos schaltest du nach einem Doppelklick rechts um.")
            mapMenu
        }
        ToolbarItem(placement:.navigation) {
            Button { if design.book.pages.isEmpty { design.propose() } else { asksPropose=true } } label:{ Label("Fotos neu verteilen",systemImage:"wand.and.stars").labelStyle(.titleAndIcon) }
                .disabled(design.loading || design.picks.isEmpty).help("Alle Fotos dieses Buchs neu auf die Seiten verteilen. Mit Rückgängig kommst du zurück.")
        }
    }
    @ToolbarContentBuilder private var bookRight: some ToolbarContent {
        if #available(macOS 26,*) { ToolbarSpacer(.flexible,placement:.primaryAction) }
        ToolbarItemGroup(placement:.primaryAction) {
            BookZoomButtons(design:design).disabled(design.loading || design.book.pages.isEmpty)
        }
        gap
        ToolbarItemGroup(placement:.primaryAction) {
            Button { design.undo() } label:{ Label("Rückgängig",systemImage:"arrow.uturn.backward") }.disabled(design.past.isEmpty).help("Letzte Änderung am Buch zurücknehmen (⌘Z)")
            Button { design.redo() } label:{ Label("Wiederholen",systemImage:"arrow.uturn.forward") }.disabled(design.future.isEmpty).help("Zurückgenommene Änderung wiederholen (⇧⌘Z)")
        }
        gap
        ToolbarItem(placement:.primaryAction) {
            Button { checksBook=true } label: { Label("Buch prüfen",systemImage:"checklist").labelStyle(.iconOnly) }
                .disabled(design.loading || design.book.pages.isEmpty).help("Buch prüfen: leere Felder, zu grobe oder fehlende Fotos, Tippfehler und mehr finden, bevor du es drucken lässt")
                .popover(isPresented:$checksBook,arrowEdge:.bottom) { BookCheckPanel(design:design) { checksBook=false; refocus() } }
        }
        gap
        ToolbarItem(placement:.primaryAction) {
            Button { design.startPreview(); refocus() } label:{ Label("Vorschau",systemImage:"book").labelStyle(.iconOnly) }
                .disabled(design.loading || design.book.pages.isEmpty).help("Vorschau: das fertige Buch durchblättern (Leertaste)")
        }
        gap
        ToolbarItem(placement:.primaryAction) {
            Button { asksExport=true } label: { Label("Fotobuch exportieren",systemImage:"square.and.arrow.up").labelStyle(.iconOnly) }
                .disabled(design.loading || design.book.pages.isEmpty || exporter.running).help("Fotobuch exportieren: als JPG-Dateien zum Drucken oder als PDF zum Ansehen ohne die App")
                .popover(isPresented:$asksExport,arrowEdge:.bottom) {
                    PageExportPanel(design:design,view:{ asksExport=false; RunLoop.main.perform { MainActor.assumeIsolated { exportDigital() } } }) { pages in
                        asksExport=false
                        // Erst dieses Fenster schließen, dann das Speichern-Fenster öffnen.
                        if let pages { RunLoop.main.perform { MainActor.assumeIsolated { exportBook(pages) } } } else { refocus() }
                    }
                }
        }
    }
    @ToolbarContentBuilder var previewItems: some ToolbarContent {
        ToolbarItem(placement:.primaryAction) {
            Button { design.endPreview(); refocus() } label:{ Text("Vorschau beenden") }.help("Zurück zum Bearbeiten (Esc)")
        }
    }
    // MARK: Bearbeiten
    func startEditing(_ u:URL) {
        inspect(u); editor.start(u)
    }
    @discardableResult func store(_ changes:[URL:PhotoEdit]) -> Bool {
        do { try edits.set(changes); return true }
        catch { library.error="Die Bearbeitung konnte nicht gespeichert werden.\n\n"+error.localizedDescription; return false }
    }
    func finishEditing() {
        guard let u=editor.url else { return }
        if editor.changed, !store([u:editor.edit]) { return }
        editor.close(); refocus()
    }
    func leaveEditor() { if editor.changed { editor.asking=true } else { editor.close(); refocus() } }
    func copyEdits(_ u:URL) {
        edits.clipboard=edits[u]
        let n=library.picks.count
        notice="Änderungen kopiert. Mit einem Rechtsklick setzt du sie in ein Foto ein"+(n > 1 ? " oder in alle \(n) ausgewählten." : ".")
    }
    func pasteEdits(_ photos:[URL]) {
        guard let folder=library.folder else { return }
        do {
            let n=try edits.paste(into:photos,folder:folder)
            notice=n == 0 ? "Diese Änderungen sind dort schon drin." : "Änderungen in \(n == 1 ? "1 Foto" : "\(n) Fotos") eingesetzt. Zurück geht es mit ⌘Z oder im Menü „Foto“."
        } catch { library.error="Die Bearbeitung konnte nicht gespeichert werden.\n\n"+error.localizedDescription }
        refocus()
    }
    /// Fragt nach, bevor sich viele Fotos auf einmal ändern.
    func askPaste() {
        let photos=library.picks, changes=edits.pasting(photos)
        guard !changes.isEmpty else { notice="Diese Änderungen sind dort schon drin."; return }
        pasting=PasteRequest(photos:photos,changed:changes.count,replaced:edits.replaced(changes))
    }
    func undoPaste() {
        guard let folder=library.folder else { return }
        do {
            let n=try edits.undoPaste(folder)
            notice=n == 0 ? "Diese Fotos hast du seitdem einzeln geändert. Sie bleiben, wie sie sind." : n == 1 ? "1 Foto sieht wieder aus wie vorher" : "\(n) Fotos sehen wieder aus wie vorher"
        } catch { library.error="Die Bearbeitung konnte nicht gespeichert werden.\n\n"+error.localizedDescription }
        refocus()
    }
    /// Tasten kommen an, während die Oberfläche noch zeichnet. Änderungen folgen deshalb direkt danach, sonst können sie verloren gehen.
    func later(_ action:@escaping @MainActor ()->Void) { DispatchQueue.main.async { action() } }
    func editKey(_ key:KeyPress) -> KeyPress.Result {
        guard key.modifiers.intersection([.command,.control,.option]).isEmpty, !editor.asking else { return .ignored }
        switch key.key {
        case .return: later(finishEditing)
        case .escape: later(leaveEditor)
        default:
            switch key.characters.lowercased() {
            case "a": later { editor.tab = .adjust }
            case "f": later { editor.tab = .filters }
            case "c": later { editor.tab = .crop }
            default: return .ignored
            }
        }
        return .handled
    }
    func setLocal(_ vision: Bool) {
        guard let folder=library.folder else { return }
        reviews.stop(); reviews.load([]); online=false; bookOrder=false; order=vision ? .local : .name
        if !vision { library.markRated(false) }
        library.open(folder,vision:vision)
    }
    func toggleProtection(_ u: URL) {
        reviews.stop()
        library.protect(u)
        if online { reviews.load(library.allowed(library.files)) }
    }
    var target: URL? { detail ?? cursor.flatMap { items.contains($0) ? $0 : nil } ?? items.first }
    var scopedFiles: [URL] {
        switch scope {
        case "Ordner": return library.allowed(library.files)
        case "Einzelfoto": return library.allowed(target.map { [$0] } ?? [])
        default: return library.allowed(library.picks)
        }
    }
    func begin(_ p: Provider) {
        pending=p
        scope=detail != nil ? "Einzelfoto" : (library.picks.isEmpty ? "Ordner" : "Auswahl")

    }

    // MARK: Seitenleiste
    func count(_ s:PhotoSection) -> Int {
        switch s { case .all: return library.visibleCount; case .picks: return library.picks.count; case .rejected: return library.rejected.count }
    }
    func sidebarButton(_ title:String,_ icon:String,current:Bool=false,action:@escaping()->Void) -> some View {
        Button(action:action) {
            Label { Text(title).lineLimit(1).truncationMode(.middle) } icon:{ Image(systemName:icon) }
                .frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
        }.buttonStyle(.plain).selectionDisabled().accessibilityAddTraits(current ? .isSelected : [])
    }
    // MARK: Projekte
    struct GroupContent { var folders=[String](), tours=[Tour](), books=[BookShelf.Info](); var isEmpty: Bool { folders.isEmpty && tours.isEmpty && books.isEmpty } }
    func content(_ g:ProjectGroup) -> GroupContent {
        GroupContent(folders:sources.paths.filter { projects.group(of:.folder($0)) == g },tours:tours.tours.filter { projects.group(of:.tour($0.id)) == g },books:shelf.books.filter { projects.group(of:.book($0.id)) == g })
    }
    var currentPath: String? { library.folder?.standardizedFileURL.path }
    /// Wohin Neues kommt: in das aufgeklappte Projekt, sonst in das des geöffneten Ordners.
    var homeGroup: ProjectGroup {
        let open=ProjectGroup(key:openGroup) ?? currentPath.map { projects.group(of:.folder($0)) } ?? .loose
        return open.project.map { projects[$0] == nil } == true ? .loose : open
    }
    /// Bücher und Touren des eigenen Projekts zuerst.
    var nearBooks: [BookShelf.Info] { let g=homeGroup; return shelf.books.filter { projects.group(of:.book($0.id)) == g }+shelf.books.filter { projects.group(of:.book($0.id)) != g } }
    var nearTours: [Tour] { let g=homeGroup; return tours.tours.filter { projects.group(of:.tour($0.id)) == g }+tours.tours.filter { projects.group(of:.tour($0.id)) != g } }
    /// Klappt ein Projekt auf und öffnet seinen zuletzt benutzten Ordner. Ohne Ordner sind auch keine Fotos zu sehen.
    func enter(_ g:ProjectGroup) {
        guard !editor.active else { return }
        openGroup=g.key
        let folders=content(g).folders
        if let currentPath, folders.contains(currentPath) { return }
        let last=(UserDefaults.standard.dictionary(forKey:"projectFolders") as? [String:String])?[g.key]
        func there(_ path:String) -> Bool { FileManager.default.fileExists(atPath:path) }
        if let next=folders.first(where:{ $0 == last && there($0) }) ?? folders.first(where:there) { openFolder(URL(fileURLWithPath:next,isDirectory:true)) } else { closeFolder() }
    }
    /// Neue Touren und Bücher kommen in das Projekt, in dem sie angelegt wurden.
    func adopt() {
        let now=Set(tours.tours.map { ProjectItem.tour($0.id) }+shelf.books.map { .book($0.id) })
        if let knownItems, let home=homeGroup.project { for item in now.subtracting(knownItems) where projects.group(of:item) == .loose { projects.assign(item,to:home) } }
        if knownItems != now { knownItems=now }
    }
    /// Vor dem Öffnen eines Buchs oder einer Tour, auch wenn es aus der Suche oder einem anderen Fenster kommt.
    func reveal(_ item:ProjectItem) {
        adopt()
        let g=projects.group(of:item)
        if openGroup != g.key { enter(g) }
    }
    /// Nimmt den Ordner aus der Liste. Ist er offen, verschwinden auch seine Fotos aus der Ansicht. Dateien bleiben unberührt.
    func removeFolder(_ path:String) {
        if currentPath == path { closeFolder() }
        if UserDefaults.standard.string(forKey:"lastImageFolder").map({ URL(fileURLWithPath:$0).standardizedFileURL.path }) == path { UserDefaults.standard.removeObject(forKey:"lastImageFolder") }
        sources.remove(path); projects.assign(.folder(path),to:nil)
    }
    /// Alles, was beim Löschen dieses Projekts verschwindet.
    func goodbye(_ id:UUID) -> ProjectFarewell? {
        guard let project=projects[id] else { return nil }
        design.flush()
        let inside=content(.project(id)), stages=Set(inside.tours.flatMap { [$0.id]+$0.stages.map(\.id) }), own=Set(inside.books.map(\.id))
        let touched=stages.isEmpty ? [] : shelf.books.filter { book in
            !own.contains(book.id) && (try? shelf.read(book.id))?.pages.contains { $0.map.map { stages.contains($0.stage) } == true || $0.list.map { stages.contains($0.tour) } == true } == true
        }
        return ProjectFarewell(id:id,name:project.name,books:inside.books.map(\.name),tours:inside.tours.map(\.name),folders:inside.folders.map(sources.name),touched:touched.map(\.name))
    }
    /// Löscht ein Projekt mit seinen Fotobüchern und Touren. Fotoordner verlassen nur die Liste, ihre Dateien bleiben unberührt.
    func deleteProject(_ id:UUID) {
        guard projects[id] != nil, !editor.active else { return }
        let group=ProjectGroup.project(id), inside=content(group)
        if let open=design.id, inside.books.contains(where:{ $0.id == open }) { design.close(keep:false) }
        if let open=tour, inside.tours.contains(where:{ $0.id == open }) { tour=nil }
        for book in inside.books { shelf.delete(book.id) }
        for t in inside.tours { tours.delete(t.id) }
        // Ließ sich etwas nicht löschen, bleibt das Projekt damit stehen. Die Meldung dazu kommt von dort.
        let rest=content(group)
        guard rest.books.isEmpty, rest.tours.isEmpty else { refocus(); return }
        for path in inside.folders { removeFolder(path) }
        projects.remove(id)
        var last=UserDefaults.standard.dictionary(forKey:"projectFolders") as? [String:String] ?? [:]
        last[group.key]=nil; UserDefaults.standard.set(last,forKey:"projectFolders")
        if openGroup == group.key { openGroup="" }
        refocus()
    }
    @ViewBuilder func folderMenu(_ path:String) -> some View {
        let url=URL(fileURLWithPath:path,isDirectory:true)
        Button("Umbenennen …") { renaming = .folder(path) }
        Button("Ordner verschieben …") { RunLoop.main.perform { MainActor.assumeIsolated { moveFolder(path) } } }.disabled(FolderRename.obstacle(url) != nil)
        Button("Im Finder zeigen") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        Divider()
        Button("Nicht verwendete Fotos löschen …") { askCleanup(path) }
        Button("Aus der Liste entfernen") { removeFolder(path) }
    }
    @ViewBuilder func projectMenu(_ id:UUID,folder:String?) -> some View {
        Button("Projekt umbenennen …") { renaming = .project(id) }
        Button("Projekt auflösen …") { removingProject=projects[id] }
        Button("Projekt löschen …",role:.destructive) { farewell=goodbye(id) }.disabled(editor.active)
        if let folder { Section("Fotoordner „\(sources.name(folder))“") { folderMenu(folder) } }
    }
    @ViewBuilder func projectRows(_ g:ProjectGroup) -> some View {
        let open=openGroup == g.key, inside=content(g), id=g.project
        // Hat ein Projekt nur einen Ordner, stehen dessen Fotos direkt darunter.
        let single=id != nil && inside.folders.count == 1 && inside.folders[0] == currentPath
        // Den kleinen Pfeil davor, seine Farbe und die Einrückung zeichnet das System. Geklickt werden kann die ganze Zeile.
        DisclosureGroup(isExpanded:Binding(get:{ open },set:{ on in later { if on { enter(g) } else if openGroup == g.key { openGroup="" } } })) {
            ForEach(inside.folders,id:\.self) { path in
                let current=path == currentPath
                if !single {
                    sidebarButton(sources.name(path),"folder",current:current) { if current { show(.all) } else { openFolder(URL(fileURLWithPath:path,isDirectory:true)) } }
                        .help(path).contextMenu { folderMenu(path) }
                }
                if current { photoRows.padding(.leading,single ? 0 : 14) }
            }
            ForEach(inside.tours) { t in
                Label(t.name,systemImage:"map").badge(t.stages.count).tag(SidebarItem.tour(t.id))
                    .contextMenu {
                        Button("Umbenennen …") { renaming = .tour(t.id) }
                        Divider()
                        Button("Löschen …") { deletingTour=t }
                    }
            }
            ForEach(inside.books) { book in
                Label(book.name,systemImage:"book.closed").badge(book.count).tag(SidebarItem.book(book.id))
                    .contextMenu { bookRowMenu(book) }
            }
            Menu {
                Button("Fotos …") { photoSource=nil; sourcePanel=true }
                Button("Karten aus komoot laden …") { komoot=KomootRun() }
                Button("Neue Tour mit Karten …") { newTour=true }
                Button("Neues Fotobuch …") { newBook=freshBook() }
            } label:{ Label("Hinzufügen …",systemImage:"plus") }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).selectionDisabled().help("Fotos, Karten oder ein Fotobuch hinzufügen")
        } label:{
            HStack(spacing:4) {
                sidebarButton(id.flatMap { projects[$0]?.name } ?? "Ohne Projekt",id == nil ? "tray" : "suitcase",current:open) { if open { openGroup="" } else { enter(g) } }
                    .accessibilityValue(open ? "aufgeklappt" : "zugeklappt")
                if open, let id {
                    Menu { projectMenu(id,folder:single ? inside.folders[0] : nil) } label:{ Image(systemName:"ellipsis") }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Projekt und Fotoordner verwalten").accessibilityLabel("Projekt verwalten")
                }
            }.contextMenu { if let id { projectMenu(id,folder:single ? inside.folders[0] : nil) } }
        }
    }
    /// Befehle für ein Fotobuch, in der Seitenleiste und im Regal gleich.
    @ViewBuilder func bookRowMenu(_ book:BookShelf.Info) -> some View {
        Button(library.picks.count == 1 ? "Ausgewähltes Foto hinzufügen" : "\(library.picks.count) ausgewählte Fotos hinzufügen") { addToBook(pickSequence,book.id) }.disabled(library.picks.isEmpty)
        Divider()
        Button("Umbenennen …") { renaming = .book(book.id) }
        Button("Duplizieren") { design.flush(); shelf.duplicate(book.id) }
        Divider()
        Button("Löschen …") { deleting=book }
    }
    /// Alle, ausgewählte und aussortierte Fotos des geöffneten Ordners.
    var photoRows: some View {
        ForEach(PhotoSection.allCases) { s in
            Label(s.title,systemImage:s.icon).badge(count(s)).tag(SidebarItem.section(s))
                .contextMenu {
                    if s == .picks {
                        bookMenu("Zu Fotobuch hinzufügen",library.picks).disabled(library.picks.isEmpty)
                        Divider()
                        Button("Vorherige Auswahl wiederherstellen") { run(.pickUndo) }.disabled(!enabled(.pickUndo))
                        pastMenu
                    }
                }
        }
    }
    var sidebar: some View {
        List(selection:Binding<SidebarItem?>(get:{ design.id.map { .book($0) } ?? tour.map { .tour($0) } ?? (wall ? .shelf : .section(section)) },set:{ next in
            // Erst nach dem Klick umschalten, sonst ändert sich die Liste mitten in ihrer eigenen Auswahl.
            guard let next else { return }
            DispatchQueue.main.async { switch next { case .shelf: openWall(); case .section(let s): show(s); case .book(let id): openBook(id); case .tour(let id): openTour(id) } }
        })) {
            // Erst sinnvoll, sobald es Bücher gibt.
            if !shelf.books.isEmpty || wall { Label("Alle Fotobücher",systemImage:"books.vertical").badge(shelf.books.count).tag(SidebarItem.shelf) }
            Section("Projekte") {
                ForEach(projects.all) { projectRows(.project($0.id)) }
                if !content(.loose).isEmpty { projectRows(.loose) }
                sidebarButton("Neues Projekt …","plus") { newProject=true }.help("Fotos, Karten und Fotobücher einer Reise zusammenfassen")
                if !sources.paths.isEmpty || !tours.tours.isEmpty || !shelf.books.isEmpty {
                    sidebarButton("Projekten zuordnen …","arrow.left.arrow.right") { sortingProjects=true }.help("Festlegen, zu welchem Projekt vorhandene Fotos, Karten und Fotobücher gehören")
                }
            }
        }.listStyle(.sidebar).navigationSplitViewColumnWidth(min:180,ideal:215,max:320)
    }

    // MARK: Symbolleiste
    func check(_ title:String,_ on:Bool,_ cmd:SheetCommand) -> some View {
        Toggle(title,isOn:Binding(get:{ on },set:{ _ in run(cmd) })).disabled(!enabled(cmd))
    }
    /// Alle gemerkten Auswahlen, falls die letzte nicht die gesuchte ist.
    var pastMenu: some View {
        Menu("Frühere Auswahl") {
            ForEach(library.earlierPicks) { old in
                Button((old.names.count == 1 ? "1 Foto" : "\(old.names.count) Fotos")+" · "+old.date.formatted(date:.abbreviated,time:.shortened)) { changePicks { library.restorePicks(old) } }
            }
        }.disabled(!library.canRestorePicks)
    }
    @ViewBuilder var pickItems: some View {
        Button("Alle Fotos auswählen  ⌘A") { run(.pickAll) }.disabled(!enabled(.pickAll))
        Button("Nach Aufnahmedatum …") { run(.pickDates) }.disabled(!enabled(.pickDates))
        Button("Auswahl aufheben  ⇧⌘A") { run(.pickNone) }.disabled(!enabled(.pickNone))
        Divider()
        Button("Vorherige Auswahl wiederherstellen  ⌥⌘A") { run(.pickUndo) }.disabled(!enabled(.pickUndo))
        pastMenu
    }
    @ViewBuilder var bookItems: some View {
        // Ohne Bücher gibt es nichts, wozu man hinzufügen könnte.
        if !nearBooks.isEmpty {
            Section(library.picks.isEmpty ? "Noch keine Fotos ausgewählt" : library.picks.count == 1 ? "1 ausgewähltes Foto hinzufügen zu" : "\(library.picks.count) ausgewählte Fotos hinzufügen zu") {
                ForEach(nearBooks) { book in Button(book.name) { addToBook(pickSequence,book.id) }.disabled(library.picks.isEmpty) }
            }
            Divider()
        }
        Button("Neues Fotobuch …") { run(.book) }
    }
    // MARK: Schritte zum Fotobuch
    var steps: PhotoSteps {
        let working=reviews.running || (library.busy && library.useVision)
        let count=reviews.running ? (reviews.processed,reviews.total) : (library.visionProcessed,library.visionTotal)
        return PhotoSteps(tidied:library.tidied,rejected:library.rejected.count,rated:library.rated || (library.useVision && !library.busy && !library.scores.isEmpty),
                          ranked:order == .local || order == .ai,progress:working ? "\(min(count.0,count.1)) von \(count.1)" : nil,picks:library.picks.count)
    }
    @ViewBuilder var stepBar: some View {
        if library.folder != nil, !library.files.isEmpty {
            StepBar(steps:steps,width:gridWidth,canTidy:enabled(.series),canRate:enabled(.vision),rating:$rating,tidy:{ run(.series) },
                    choice:RateChoice(now:online ? .ai(provider) : library.useVision ? .vision : .none,start:rate),pick:{ pickItems },book:{ bookItems })
        }
    }
    func rate(_ way: RateChoice.Way) {
        rating=false
        let cmd: SheetCommand
        switch way {
        case .none: cmd = .manual
        case .vision: cmd = .vision
        case .ai(.local): cmd = .lm
        case .ai(.claude): cmd = .claude
        case .ai(.openAI): cmd = .openAI
        }
        // Erst ist das kleine Fenster zu, dann geht das nächste auf.
        Task { @MainActor in await Task.yield(); run(cmd) }
    }
    var sortMenu: some View {
        Menu {
            Picker("Reihenfolge",selection:Binding(get:{ selection && bookOrder ? "Eigene" : order.rawValue },set:{ value in
                if value=="Eigene" { bookOrder=true }
                else if let choice=Order(rawValue:value) { selectOrder(choice) }
            })) {
                if selection { Text("Eigene Reihenfolge").tag("Eigene") }
                Text("Dateiname").tag(Order.name.rawValue)
                Text("Aufnahmedatum").tag(Order.date.rawValue)
                if library.useVision { Text("Bewertung · Apple Vision").tag(Order.local.rawValue) }
                if online { Text("Bewertung · "+provider.rawValue).tag(Order.ai.rawValue) }
            }.pickerStyle(.inline)
            if selection && !bookOrder {
                Divider()
                Button("Als eigene Reihenfolge übernehmen") { library.replacePicks(items,best:library.best); bookOrder=true; refocus() }
                    .disabled(library.picks.isEmpty || search.active || (order == .date && dates.loading))
            }
        } label:{ Label("Sortieren",systemImage:"arrow.up.arrow.down") }.help("Fotos sortieren").disabled(library.folder==nil || section == .rejected)
    }
    var viewMenu: some View {
        Menu {
            Section("Hilfslinien") {
                check("Goldener Schnitt",guide == .gold || guide == .both,.golden)
                check("Diagonalen",guide == .diag || guide == .both,.diagonal)
            }
            Section("Ansicht") {
                check("Kopfüber betrachten",inverted,.invert)
                Button("Foto drehen") { run(.rotate) }.disabled(!enabled(.rotate))
            }
        } label:{ Label("Hilfslinien",systemImage:"squareshape.split.3x3") }.help("Hilfslinien und Ansicht").disabled(library.folder==nil)
    }
    @ToolbarContentBuilder var editorItems: some ToolbarContent {
        ToolbarItem(placement:.navigation) {
            Slider(value:$editor.zoom,in:1...4) { Text("Zoom") }.labelsHidden().frame(width:90).help("Vergrößern").disabled(editor.tab == .crop)
        }
        ToolbarItem(placement:.principal) {
            Picker("Bearbeiten",selection:$editor.tab) { ForEach(EditTab.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).labelsHidden()
        }
        ToolbarItemGroup(placement:.primaryAction) {
            Button("Zurück zum Original") { editor.resetFrame(); editor.edit=PhotoEdit() }
                .disabled(editor.edit.isNeutral).help("Alle Bearbeitungen dieses Fotos entfernen")
        }
        gap
        ToolbarItemGroup(placement:.primaryAction) {
            Button {} label:{ Label("Original zeigen",systemImage:"square.split.2x1").labelStyle(.iconOnly) }
                .buttonStyle(HoldStyle { editor.showOriginal=$0 }).help("Gedrückt halten, um das Original zu sehen · M")
            Toggle(isOn:Binding(get:{ editor.edit.wandOn },set:{ _ in editor.wave() })) { Label("Automatisch verbessern",systemImage:"wand.and.stars") }
                .disabled(editor.waving || editor.image == nil).help("Regler automatisch einstellen, noch ein Klick stellt sie zurück")
            Button { editor.rotate() } label:{ Label("Drehen",systemImage:"rotate.left") }.help("Nach links drehen")
        }
        ToolbarItem(placement:.confirmationAction) { Button("Fertig",action:finishEditing).help("Sichern und schließen · ↩") }
    }
    @ToolbarContentBuilder var toolbarItems: some ToolbarContent {
        if editor.active { editorItems } else if design.leaf != nil { previewItems } else if design.active { designItems } else if tour != nil { tourItems } else if wall { wallItems } else { browseItems }
    }
    @ToolbarContentBuilder var browseItems: some ToolbarContent {
        if let u=detail {
            ToolbarItem(placement:.navigation) {
                Button { inspect(nil) } label:{ Label("Zurück zur Übersicht",systemImage:"chevron.left") }.help("Zurück zur Übersicht · Esc")
            }
            ToolbarItemGroup(placement:.primaryAction) {
                Button { step(-1) } label:{ Label("Voriges Foto",systemImage:"arrow.left") }.disabled(items.first==u).help("Voriges Foto · ←")
                Button { step(1) } label:{ Label("Nächstes Foto",systemImage:"arrow.right") }.disabled(items.last==u).help("Nächstes Foto · →")
            }
            gap
            ToolbarItem(placement:.primaryAction) {
                Button("Bearbeiten") { run(.edit) }.disabled(!enabled(.edit)).help("Foto bearbeiten · ↩")
            }
            gap
        }
        ToolbarItemGroup(placement:.primaryAction) { sortMenu; viewMenu }
        gap
        ToolbarItem(placement:.primaryAction) {
            // Mit Beschriftung, weil das Symbol allein leicht übersehen wird.
            Toggle(isOn:Binding(get:{ showPlaces },set:{ _ in run(.places) })) { Label("Orte",systemImage:"mappin.and.ellipse").labelStyle(.titleAndIcon) }
                .disabled(!enabled(.places)).help(showPlaces ? "Ortsnamen auf den Fotos ausblenden · O" : "Ortsnamen auf den Fotos anzeigen und mit exportieren · O")
        }
        gap
        ToolbarItem(placement:.primaryAction) {
            Button(action:export) { Label("Exportieren",systemImage:"square.and.arrow.up") }
                .help("Auswahl in deiner Reihenfolge in einen neuen Ordner kopieren · E").disabled(!enabled(.export))
        }
        ToolbarItem(placement:.primaryAction) {
            Button { showInfo.toggle() } label:{ Label("Informationen",systemImage:"info.circle") }.help("Informationen ein- oder ausblenden · I")
        }
        if detail == nil {
            gap
            ToolbarItem(placement:.primaryAction) {
                SearchField(search:search,leave:refocus).frame(minWidth:120,idealWidth:170,maxWidth:200).disabled(library.folder==nil)
            }
        }
    }

    // MARK: Übersicht
    func card(_ u: URL, active: Bool) -> some View {
        let picked=library.pickPositions[u] != nil
        return VStack(spacing:6) {
            Photograph(url:u,pixels:800,guide:guide,turns:(rotations[u] ?? 0)+(inverted ? 2 : 0),places:showPlaces,backdrop:Color.primary.opacity(0.05))
                // Die Vorschau enthält einen Scrollbereich, der sonst Mausbewegungen abfängt.
                .allowsHitTesting(false)
                .aspectRatio(1.4,contentMode:.fit).clipShape(RoundedRectangle(cornerRadius:12,style:.continuous))
                .overlay(alignment:.topLeading) {
                    if manualSequence, let i=library.pickPositions[u] {
                        Text("\(i+1)").font(.callout.weight(.semibold)).monospacedDigit().foregroundStyle(.white)
                            .padding(.horizontal,8).padding(.vertical,2).background(Color.accentColor,in:Capsule()).padding(7)
                    }
                }
                .overlay(alignment:.topTrailing) {
                    if section != .rejected {
                        Button { toggle(u); refocus() } label:{
                            Image(systemName:picked ? "checkmark.circle.fill" : "circle").font(.title2)
                                .symbolRenderingMode(.palette).foregroundStyle(.white,picked ? Color.accentColor : .white)
                                .background(Circle().fill(.black.opacity(0.35)).padding(2)).opacity(picked || hovered==u ? 1 : 0.65)
                        }.buttonStyle(.plain).padding(7).help(picked ? "Aus der Auswahl entfernen · X" : "Auswählen · X")
                            .accessibilityLabel(picked ? "Aus Auswahl entfernen" : "Auswählen")
                    }
                }
                .padding(3)
                .overlay { RoundedRectangle(cornerRadius:15,style:.continuous).strokeBorder(active ? Color.accentColor : .clear,lineWidth:3) }
            HStack(spacing:5) {
                if library.best==u { Image(systemName:"star.fill").foregroundStyle(.yellow).accessibilityLabel("Best Shot") }
                if variants.contains(u) { Image(systemName:"square.stack.fill").foregroundStyle(.secondary).accessibilityLabel("Zum Vergleich markiert") }
                if library.protectedNames.contains(u.lastPathComponent) { Image(systemName:"lock.fill").foregroundStyle(.secondary).accessibilityLabel("Ohne KI") }
                if edits.isEdited(u) { Image(systemName:"slider.horizontal.3").foregroundStyle(.secondary).accessibilityLabel("Bearbeitet") }
                if sense.blurry(u) { Image(systemName:"eye.trianglebadge.exclamationmark").foregroundStyle(.secondary).help("Vielleicht unscharf").accessibilityLabel("Vielleicht unscharf") }
                Text(u.deletingPathExtension().lastPathComponent).lineLimit(1).truncationMode(.middle).accessibilityValue(active ? "Markiert" : "")
                if let s=score(u), order == .local || order == .ai, !manualSequence { Text("\(s)").monospacedDigit().foregroundStyle(.secondary) }
            }.font(.callout)
        }.contentShape(Rectangle())
        .onTapGesture { cursor=u; refocus() }
        .simultaneousGesture(TapGesture(count:2).onEnded { inspect(u) })
        .onHover { inside in
            if inside { hovered=u } else if hovered==u { hovered=nil } }
        .contextMenu { cardMenu(u,picked:picked) }
    }
    @ViewBuilder func cardMenu(_ u:URL,picked:Bool) -> some View {
        Button("Großansicht") { inspect(u) }
        if section == .rejected {
            Button("Zurückholen") { restore(u) }
        } else {
            Divider()
            Button(picked ? "Aus der Auswahl entfernen" : "Auswählen") { toggle(u) }
            if picked && library.picks.count > 1 {
                bookMenu("Auswahl (\(library.picks.count) Fotos) zu Fotobuch hinzufügen",library.picks)
                bookMenu("Nur dieses Foto zu Fotobuch hinzufügen",[u])
            } else { bookMenu("Zu Fotobuch hinzufügen",[u]) }
            Divider()
            Button(library.best==u ? "Best Shot aufheben" : "Als Best Shot markieren") { library.bestShot(u) }
            if manualSequence {
                Divider()
                Button("Nach vorn") { move(u,-1) }.disabled(library.picks.first==u)
                Button("Nach hinten") { move(u,1) }.disabled(library.picks.last==u)
            }
            Divider()
            Button(variants.contains(u) ? "Vergleichsmarke lösen" : "Für Vergleich markieren") { pinCursor(u);run(.markVariant) }.disabled(library.protectedNames.contains(u.lastPathComponent))
            Button(library.protectedNames.contains(u.lastPathComponent) ? "KI-Sperre aufheben" : "Für KI sperren") { toggleProtection(u) }
            Button("Ansicht drehen") { rotate(u) }
            Divider()
            Button("Bearbeiten") { startEditing(u) }
            Button("Änderungen kopieren") { copyEdits(u) }.disabled(!edits.isEdited(u))
            Button("Änderungen in dieses Foto einsetzen") { pasteEdits([u]) }.disabled(edits.clipboard==nil)
            if library.picks.count > 1 { Button(AppMenus.pasteAll(library.picks.count)) { run(.pasteAll) }.disabled(!enabled(.pasteAll)) }
            if let last=edits.lastPaste(library.folder) { Button(AppMenus.pasteUndo(last.photos.count)) { run(.pasteUndo) } }
            Button("Zurück zum Original") { store([u:PhotoEdit()]) }.disabled(!edits.isEdited(u))
            Divider()
            Button("Ort und Datum festlegen …") { noting=PhotoNoteRequest(u,in:sectionItems) }
            Button("Aussortieren") { discard(u) }
        }
        Button("Im Finder zeigen") { NSWorkspace.shared.activateFileViewerSelecting([u]) }
    }
    func sortableCard(_ u:URL,active:Bool,_ reader:ScrollViewProxy) -> some View {
        card(u,active:active).opacity(dragged==u ? 0.4 : 1)
            .background(GeometryReader { geo in
                let frame=geo.frame(in:.named("cards"))
                Color.clear.onAppear { frames.rects[u]=frame }.onDisappear { frames.rects[u]=nil }
                    .onChange(of:frame) { _,now in frames.rects[u]=now }
            })
            .simultaneousGesture(DragGesture(minimumDistance:5,coordinateSpace:.named("cards"))
                .updating($dragging) { _,state,_ in state=true }
                .onChanged { drag(u,to:$0.location,reader) })
    }
    /// Kleines Bild, das beim Verschieben an der Maus hängt.
    @ViewBuilder var dragPreview: some View {
        if let dragged {
            Photograph(url:dragged,pixels:800,guide:.off,turns:(rotations[dragged] ?? 0)+(inverted ? 2 : 0),backdrop:.clear)
                .frame(width:150,height:107).shadow(radius:6).position(dragPoint).allowsHitTesting(false)
        }
    }
    var grid: some View {
        let activeURL = target
        return ScrollViewReader { reader in
            ScrollView {
                LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:12),count:columns),spacing:16) {
                    ForEach(items,id:\.self) { u in
                        if manualSequence {
                            sortableCard(u,active:u == activeURL,reader)
                        } else { card(u,active:u == activeURL) }
                    }
                }.padding(16)
                .overlay { dragPreview }
                .coordinateSpace(name:"cards")
                // Jeder Bereich bekommt eigene Karten, sonst bleiben Nummern und Markierung vom vorigen stehen.
                .id("\(section)-\(manualSequence)")
            }
            .background(GeometryReader { geo in Color.clear.onAppear { gridWidth=geo.size.width }.onChange(of:geo.size.width) { _,w in gridWidth=w } })
            // Greift auch, wenn macOS das Ziehen abbricht.
            .onChange(of:dragging) { _,active in if !active, dragged != nil { dragged=nil; library.save(); refocus() } }
            .onChange(of:cursor) { _,u in if let u { reader.scrollTo(u) } }
            .onChange(of:detail) { _,u in if u==nil,let cursor { reader.scrollTo(cursor) } }
        }.floatingBar(.top) { VStack(spacing:0) { stepBar; searchPlaces } }.clearTopEdge()
        .overlay { if library.folder == nil { WelcomeView(choose:choose,photos:{ photosPanel=true }) } else if items.isEmpty { emptyState } }
    }
    @ViewBuilder var searchPlaces: some View {
        if search.active {
            let current=library.folder?.standardizedFileURL.path
            SearchPlaces(folders:sources.paths.filter { $0 != current && search.matches(sources.name($0)) }.map { ($0,sources.name($0)) },books:shelf.books.filter { search.matches($0.name) },
                         openFolder:{ openFolder(URL(fileURLWithPath:$0,isDirectory:true)) },openBook:openBook)
        }
    }
    /// Setzt den Cursor ins Suchfeld. Aus der Großansicht geht es dafür zurück zur Übersicht.
    func find() {
        guard library.folder != nil, !confirming, !help else { return }
        if detail != nil { inspect(nil) }
        search.wantsFocus=true
    }
    @ViewBuilder var emptyState: some View {
        if search.active, !sectionItems.isEmpty {
            ContentUnavailableView {
                Label("Keine Fotos gefunden",systemImage:"magnifyingglass")
            } description:{
                Text("Unter „\(section.title)“ passt nichts zu „\(search.text)“. Gesucht wird nach Dateiname, nach Inhalten wie „Strand“ oder „Hund“ und nach Orten, die die App schon kennt. Mit „Orte“ in der Leiste lernt sie weitere."+(sense.running ? " Die Inhalte werden gerade noch erkannt, bisher bei \(sense.done) von \(sense.total) Fotos." : ""))
            } actions:{ Button("Suche löschen") { search.text=""; refocus() } }
        } else { emptySection }
    }
    @ViewBuilder var emptySection: some View {
        switch section {
        case .all:
            ContentUnavailableView {
                Label(library.busy ? "Fotos werden gelesen" : "Keine Fotos",systemImage:"photo.on.rectangle")
            } description:{
                Text(library.busy ? library.status : library.files.isEmpty ? "In diesem Ordner liegen keine Fotodateien." : "Alle Fotos dieses Ordners sind aussortiert.")
            } actions:{ if !library.busy { Button("Anderen Ordner öffnen …",action:choose) } }
        case .picks:
            ContentUnavailableView {
                Label("Noch nichts ausgewählt",systemImage:"checkmark.circle")
            } description:{ Text("Wähle unter „Alle Fotos“ deine Lieblinge aus. Hier bringst du sie dann in deine Reihenfolge.") } actions:{
                if let old=library.earlierPicks.first {
                    Button("Vorherige Auswahl wiederherstellen (\(old.names.count == 1 ? "1 Foto" : "\(old.names.count) Fotos"))") { run(.pickUndo) }.buttonStyle(.borderedProminent)
                }
                Button("Alle Fotos zeigen") { show(.all) }
            }
        case .rejected:
            ContentUnavailableView("Nichts aussortiert",systemImage:"eye.slash",description:Text("Mit H sortierst du Fotos aus. Die Dateien bleiben dabei erhalten."))
        }
    }

    // MARK: Großansicht
    func viewer(_ u: URL) -> some View {
        GeometryReader { geo in
            let split=comparing && library.best != nil && library.best != u
            let layout=geo.size.width>680 ? AnyLayout(HStackLayout(spacing:2)) : AnyLayout(VStackLayout(spacing:2))
            layout {
                if split, let best=library.best {
                    Photograph(url:best,pixels:2048,guide:guide,turns:(rotations[best] ?? 0)+(inverted ? 2 : 0),places:showPlaces)
                        .overlay(alignment:.topLeading) { Label("Best Shot",systemImage:"star.fill").font(.callout.weight(.semibold)).padding(8).background(.regularMaterial,in:Capsule()).padding(10) }
                }
                Photograph(url:u,pixels:zoom>1 ? 4096 : 1600,guide:guide,turns:(rotations[u] ?? 0)+(inverted ? 2 : 0),zoom:zoom,places:showPlaces).id(u)
                    .onTapGesture(count:2) { inspect(nil) }
            }.clipped()
        }
    }

    // MARK: Infobereich
    func infoButton(_ title:String,_ icon:String,_ cmd:SheetCommand,_ u:URL) -> some View {
        Button { pinCursor(u); run(cmd) } label:{
            HStack(spacing:8) { Image(systemName:icon).frame(width:18); Text(title); Spacer(minLength:4); Keycap(key:cmd.key) }.frame(maxWidth:.infinity)
        }.disabled(!enabled(cmd,u))
    }
    @ViewBuilder var infoPanel: some View {
        if let u=target {
            let locked=library.protectedNames.contains(u.lastPathComponent)
            ScrollView {
                VStack(alignment:.leading,spacing:14) {
                    if detail==nil {
                        Photograph(url:u,pixels:800,guide:.off,turns:(rotations[u] ?? 0)+(inverted ? 2 : 0),backdrop:.clear)
                            .aspectRatio(1.4,contentMode:.fit).clipShape(RoundedRectangle(cornerRadius:12,style:.continuous)).accessibilityHidden(true)
                    }
                    VStack(alignment:.leading,spacing:3) {
                        Text(u.deletingPathExtension().lastPathComponent).font(.headline).lineLimit(2).textSelection(.enabled)
                        if let i=library.pickPositions[u] { Text("Position \(i+1) von \(library.picks.count) in der Auswahl").font(.callout).foregroundStyle(.secondary) }
                    }
                    if online, !locked, let v=reviews.values[u] {
                        VStack(alignment:.leading,spacing:6) {
                            HStack(alignment:.firstTextBaseline) { Text("\(v.score)").font(.title.weight(.semibold)).monospacedDigit(); Text("von 100 · "+provider.rawValue).font(.callout).foregroundStyle(.secondary) }
                            Text(v.reason).font(.callout).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
                            ForEach([("Moment",v.moment),("Komposition",v.composition),("Licht",v.light),("Ausführung",v.craft)],id:\.0) { row in
                                LabeledContent(row.0) { Text("\(row.1)").monospacedDigit() }.font(.callout)
                            }
                        }
                        Divider()
                    } else if !online, let s=library.scores[u.lastPathComponent] {
                        HStack(alignment:.firstTextBaseline) { Text("\(s)").font(.title.weight(.semibold)).monospacedDigit(); Text("von 100 · Apple Vision").font(.callout).foregroundStyle(.secondary) }
                        Divider()
                    }
                    VStack(spacing:7) {
                        if section == .rejected {
                            infoButton("Zurückholen","arrow.uturn.backward",.restore,u)
                        } else {
                            infoButton(library.pickPositions[u] != nil ? "Aus Auswahl entfernen" : "Auswählen",library.pickPositions[u] != nil ? "checkmark.circle.fill" : "checkmark.circle",.pick,u)
                            infoButton(library.best==u ? "Best Shot aufheben" : "Best Shot",library.best==u ? "star.fill" : "star",.best,u)
                            if library.best != nil && library.best != u { infoButton("Mit Best Shot vergleichen","rectangle.split.2x1",.compare,u) }
                            infoButton("Bearbeiten","slider.horizontal.3",.edit,u)
                            infoButton(variants.contains(u) ? "Vergleichsmarke lösen" : "Für Vergleich markieren","square.stack",.markVariant,u)
                            infoButton(locked ? "KI-Sperre aufheben" : "Für KI sperren",locked ? "lock.fill" : "lock.open",.protect,u)
                            infoButton("Aussortieren","eye.slash",.discard,u)
                        }
                    }.controlSize(.large)
                    Divider()
                    PhotoFactsView(url:u)
                }.padding(14)
            }
        } else {
            ContentUnavailableView("Kein Foto markiert",systemImage:"info.circle")
        }
    }

    // MARK: Statusleiste
    var statusText: String {
        if showPlaces && placeNames.problem { return "Die Ortsnamen sind gerade nicht abrufbar. Die App versucht es gleich noch einmal." }
        if search.active && sense.running { return "Inhalte werden erkannt · \(sense.done) von \(sense.total) Fotos. Alles bleibt auf diesem Mac." }
        if section == .rejected { return "Die Dateien bleiben im Ordner. Z holt ein Foto zurück." }
        if manualSequence && !library.picks.isEmpty { return "Fotos ziehen, um die Reihenfolge zu ändern. Oder mit ⌥← und ⌥→ verschieben." }
        // Abgebrochen: So viele sind schon fertig.
        if order == .ai, section != .all || reviews.values.count < requested.count { return "\(provider.rawValue) · \(reviews.values.count) bewertet" }
        if library.useVision, section != .all { return "Apple Vision · "+library.status }
        // Der nächste Schritt auf dem Weg zum Buch.
        guard section == .all, !library.busy, !library.files.isEmpty else { return "" }
        return steps.hint
    }
    /// Die Bewertung läuft und gehört zu dem, was gerade zu sehen ist.
    private var showsRating: Bool { (reviews.running || (library.busy && library.useVision && library.visionTotal > 0)) && hasStatus }
    private var hasStatus: Bool { library.folder != nil && !editor.active && !design.active && tour == nil && !wall }
    /// Karte unten in der Mitte, genau wie beim Export.
    var ratingCard: some View {
        let batch=reviews.running
        let done=batch ? reviews.processed : library.visionProcessed
        let total=batch ? reviews.total : library.visionTotal
        return VStack(alignment:.leading,spacing:10) {
            HStack {
                Text((batch ? provider.rawValue : "Apple Vision")+" bewertet …").font(.headline)
                Spacer()
                Text("\(min(done,total)) von \(total)").monospacedDigit().foregroundStyle(.secondary)
            }
            ProgressView(value:Double(min(done,total)),total:Double(max(total,1))).progressViewStyle(.linear)
                .accessibilityLabel("KI-Fortschritt").accessibilityValue("\(done) von \(total)")
            HStack {
                Text("Danach stehen die besten Fotos vorn.").font(.callout).foregroundStyle(.secondary)
                Spacer()
                if batch { Button("Stopp") { reviews.stop() } }
            }
        }.padding(16).frame(width:340).glassPanel()
    }
    /// In der Mitte ein Hinweis, rechts die Größe der Fotos. Beides schwebt über den Fotos. Im schmalen Fenster steht der Hinweis darüber.
    var statusBar: some View {
        let text=showsRating ? "" : statusText
        return GlassGroup {
            if text.isEmpty { HStack { Spacer(minLength:0); statusTools.modifier(StatusPill()) } }
            else {
                ViewThatFits(in:.horizontal) {
                    HStack(spacing:12) {
                        Color.clear.frame(height:1).frame(maxWidth:.infinity)
                        hintPill(text).fixedSize()
                        statusTools.modifier(StatusPill()).fixedSize().frame(maxWidth:.infinity,alignment:.trailing)
                    }
                    VStack(spacing:8) {
                        hintPill(text)
                        HStack { Spacer(minLength:0); statusTools.modifier(StatusPill()) }
                    }
                }
            }
        }.controlSize(.small).padding(.horizontal,12).padding(.top,6).padding(.bottom,10)
    }
    private func hintPill(_ text:String) -> some View {
        Text(text).font(.body.weight(.medium)).multilineTextAlignment(.center).padding(.vertical,8).modifier(StatusPill())
    }
    private var statusTools: some View {
        HStack(spacing:12) {
            if !variants.isEmpty {
                Button("\(variants.count) vergleichen …") { run(.compareVariants) }.disabled(!enabled(.compareVariants)).help("Markierte Varianten vergleichen · C")
                Button { variants=[] } label:{ Image(systemName:"xmark.circle.fill") }.buttonStyle(.plain).foregroundStyle(.secondary).help("Alle Vergleichsmarken lösen").accessibilityLabel("Alle Vergleichsmarken lösen")
            }
            if detail==nil {
                Image(systemName:"photo").imageScale(.small).foregroundStyle(.secondary).accessibilityHidden(true)
                Slider(value:$tileWidth,in:100...380).frame(width:110).accessibilityLabel("Vorschaugröße")
                Image(systemName:"photo").imageScale(.large).foregroundStyle(.secondary).accessibilityHidden(true)
            } else {
                Button { adjust(-1) } label:{ Image(systemName:"minus.magnifyingglass") }.disabled(zoom<=1).help("Verkleinern · −").accessibilityLabel("Verkleinern")
                Text("\(Int(zoom*100)) %").monospacedDigit()
                Button { adjust(1) } label:{ Image(systemName:"plus.magnifyingglass") }.disabled(zoom>=4).help("Vergrößern · +").accessibilityLabel("Vergrößern")
            }
        }
    }

    // MARK: Fenster
    /// Etwas anderes liegt über der Übersicht. Sie bleibt dann nur im Hintergrund bereit.
    private var covered: Bool { detail != nil || editor.active || design.active || tour != nil || wall }
    var content: some View {
        VStack(spacing:0) {
            ZStack {
                grid.opacity(covered ? 0 : 1).allowsHitTesting(!covered).accessibilityHidden(covered)
                if let u=detail { viewer(u).background(Color(nsColor:.windowBackgroundColor)) }
                if editor.active { EditorView(session:editor).background(Color(nsColor:.windowBackgroundColor)) }
                if design.active, design.leaf == nil { BookDesignView(design:design,width:bookPageWidth,resize:{ bookPageWidth=$0 },offers:design.picks.isEmpty ? bookOffers : [],fill:{ fillBook($0) }).background(Color(nsColor:.windowBackgroundColor)) }
                if design.leaf != nil { BookPreview(design:design).background(Color(nsColor:.windowBackgroundColor)) }
                if wall { wallView.frame(maxWidth:.infinity,maxHeight:.infinity).background(Color(nsColor:.windowBackgroundColor)) }
                if let tour {
                    TourView(shelf:tours,id:tour,books:nearBooks,insert:addMaps,komoot:{ komoot=KomootRun(into:tour) }).id(tour).background(Color(nsColor:.windowBackgroundColor))
                }
            }.overlay(alignment:.bottom) {
                VStack(spacing:0) {
                if exporter.running { ExportCard(job:exporter).padding(20) }
                else if let notice {
                    Text(notice).font(.callout.weight(.medium)).multilineTextAlignment(.center).frame(maxWidth:notice.count > 60 ? 560 : nil).fixedSize(horizontal:false,vertical:true).padding(.horizontal,16).padding(.vertical,9).onGlass(Capsule()).padding(20)
                        .task(id:notice) { try? await Task.sleep(for:.seconds(notice.count > 60 ? 9 : 3)); if !Task.isCancelled { self.notice=nil } }
                }
                if showsRating, !exporter.running { ratingCard.padding(20) }
                }
            }.floatingBar(.bottom) { if hasStatus { statusBar } }
        }.frame(minWidth:380,minHeight:320).focusable().focusEffectDisabled().focused($focused)
        .onKeyPress(phases:.down,action:handle)
        // M zeigt das Original nur, solange die Taste unten ist.
        .onKeyPress(characters:CharacterSet(charactersIn:"mM"),phases:.all) { key in
            guard editor.active, !editor.asking else { return .ignored }
            if key.phase == .up { later { editor.showOriginal=false }; return .handled }
            guard key.modifiers.intersection([.command,.control,.option]).isEmpty else { return .ignored }
            if key.phase == .down { later { editor.showOriginal=true } }
            return .handled
        }
        .onChange(of:focused) { _,now in if !now { editor.showOriginal=false } }
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didResignActiveNotification)) { _ in editor.showOriginal=false }
        .onCommand(#selector(NSResponder.selectAll(_:))) { if !confirming, !help { run(.pickAll) } }
        .modifier(PasteAll(request:$pasting,undo:!confirming && !help && enabled(.pasteUndo) ? { run(.pasteUndo) } : nil,paste:pasteEdits,leave:refocus))
        .navigationTitle(design.active ? design.book.name : tour != nil ? tours[tour!]?.name ?? "Karten" : wall ? "Alle Fotobücher" : library.folder == nil ? "Fotobuch" : detail?.deletingPathExtension().lastPathComponent ?? section.title)
        .navigationSubtitle(design.active ? bookCount : tour != nil ? "Karten" : wall ? (shelf.books.count == 1 ? "1 Fotobuch" : "\(shelf.books.count) Fotobücher") : library.folder.map { sources.name($0.standardizedFileURL.path)+" · "+(items.count==1 ? "1 Foto" : "\(items.count) Fotos") } ?? "")
        .toolbar { toolbarItems }
        .modifier(OwnTitle(on:design.active && design.leaf == nil && !editor.active))
        .inspector(isPresented:Binding(get:{ showInfo && library.folder != nil && !editor.active && !design.active && tour == nil && !wall },set:{ if library.folder != nil, !editor.active, !design.active, tour == nil, !wall { showInfo=$0 } })) {
            infoPanel.inspectorColumnWidth(min:220,ideal:250,max:360)
        }
    }
    var workspace: some View {
        let t=target
        let available=wall && !sheetOpen ? [.folder,.photosApp,.book] : confirming || help ? [] : Set(SheetCommand.allCases.filter { enabled($0,t) })
        return NavigationSplitView(columnVisibility:$sidebarShown) { sidebar.disabled(editor.active) } detail:{ content }
        .focusedSceneValue(\.windowActions,WindowActions(enabled:available,picks:library.picks.count,pasted:edits.lastPaste(library.folder)?.photos.count ?? 0,run:{ run($0) },search:openCommands,find:find,tips:{ if !sheetOpen, !editor.active { bookTips=true } }))
        .onChange(of:placeNames.names) { _,names in search.see(names) }
        .onChange(of:library.files) { _,files in search.use(files); sense.use(files,locked:library.protectedNames); if search.active { sense.start() }; if order == .date { dates.load(files) }; if online { reviews.load(library.allowed(files)) }; sortFiles() }
        .onChange(of:library.scores) { _,_ in sortFiles() }
        // Erst wer sucht, braucht die Inhalte.
        .onChange(of:search.active) { _,on in if on { sense.start() } }
        .onChange(of:sense.looks) { _,looks in search.know(looks) }
        .onChange(of:order) { _,_ in sortFiles() }
        .onChange(of:dates.values) { _,_ in if order == .date { sortFiles() } }
        .onChange(of:dates.loading) { _,on in if !on, order == .date { sortFiles(); applyOrder() } }
        // Erst der ganze Ordner macht den Schritt fertig, nicht einzelne Fotos.
        .onChange(of:reviews.running) { _,on in if !on, online, scope == "Ordner", reviews.total > 0, reviews.processed == reviews.total, reviews.message == nil { library.markRated(true) } }
        .onChange(of:reviews.values.count) { _,n in if order == .ai { sortFiles() } }
        .onChange(of:design.leaf != nil) { _,on in withAnimation { sidebarShown=on ? .detailOnly : .automatic } }
        .onChange(of:library.bookID) { _,_ in design.close();variants=[];detail=nil;pinCursor(nil);reviews.load([]);online=false;section = .all;order=library.useVision ? .local : .name }
        .onChange(of:tours.tours.map(\.id)) { _,_ in adopt() }
        .onChange(of:shelf.books.map(\.id)) { _,_ in adopt() }
        .onChange(of:library.rejected) { _,_ in variants=library.allowed(variants) }
        .onChange(of:library.protectedNames) { _,names in variants=library.allowed(variants); sense.use(library.files,locked:names); if search.active { sense.start() } }
    }
    var body:some View {
        workspace
        .sheet(isPresented:$photosPanel,onDismiss:{focused=true}) {
            PhotosImportPanel(done:{ result in
                photosPanel=false
                openFolder(result.folder); namePhotos(result.folder)
                if result.failed>0 { library.error="\(result.failed) von \(result.total) Fotos konnten nicht kopiert werden. Du kannst den Import noch einmal versuchen.\n\n"+(result.reason ?? "") }
            },close:{ photosPanel=false })
        }
        .sheet(isPresented:$bookTips,onDismiss:{focused=true}) {
            BookTips { bookTips=false }
        }
        .sheet(item:$digital,onDismiss:{focused=true}) { file in
            DigitalPanel(file:file,open:{ digital=nil; NSWorkspace.shared.open(file.url) },show:{ digital=nil; NSWorkspace.shared.activateFileViewerSelecting([file.url]) },close:{ digital=nil })
        }
        .sheet(item:$finished,onDismiss:{focused=true}) { book in
            FinishedPanel(book:book,show:{ finished=nil; NSWorkspace.shared.open(book.folder) },close:{ finished=nil })
        }
        .sheet(item:$newBook,onDismiss:{
            focused=true
            if tipsNext { tipsNext=false; UserDefaults.standard.set(true,forKey:BookTips.seenKey); DispatchQueue.main.async { bookTips=true } }
        }) { request in
            NewBookPanel(request:request,create:{ createBook(request,$0,$1,$2,$3) },close:{ newBook=nil })
        }
        .sheet(isPresented:$sourcePanel,onDismiss:{
            focused=true
            let next=photoSource; photoSource=nil
            // Erst wenn dieses Fenster ganz zu ist, kann das nächste aufgehen.
            if let next { DispatchQueue.main.async { if next == .folder { choose() } else { photosPanel=true } } }
        }) {
            NewPhotosPanel(choose:{ source,name in photoSource=source; photoName=name; sourcePanel=false },close:{ photoName=""; sourcePanel=false })
        }
        .sheet(item:$cleanup,onDismiss:{focused=true}) { plan in
            FolderCleanupPanel(plan:plan,delete:{ runCleanup(plan,$0) },close:{ cleanup=nil })
        }
        .sheet(item:$renaming,onDismiss:{focused=true}) { target in
            switch target {
            case .folder(let path):
                RenamePanel(folder:URL(fileURLWithPath:path,isDirectory:true),name:sources.name(path),save:{ renameFolder(path,$0,inFinder:$1) },close:{ renaming=nil })
            case .project(let id):
                RenamePanel(folder:nil,heading:"Projekt umbenennen",name:projects[id]?.name ?? "",save:{ name,_ in projects.rename(id,name); return nil },close:{ renaming=nil })
            case .book(let id):
                RenamePanel(folder:nil,name:shelf.books.first { $0.id == id }?.name ?? "",save:{ name,_ in
                    if design.id == id { design.rename(name) } else { shelf.rename(id,name) }
                    return nil
                },close:{ renaming=nil })
            case .tour(let id):
                RenamePanel(folder:nil,heading:"Tour umbenennen",name:tours[id]?.name ?? "",save:{ name,_ in tours.change(id) { $0.name=name }; return nil },close:{ renaming=nil })
            }
        }
        .confirmationDialog("Fotobuch „\(deleting?.name ?? "")“ löschen?",isPresented:Binding(get:{ deleting != nil },set:{ if !$0 { deleting=nil } }),presenting:deleting) { book in
            Button("Löschen",role:.destructive) { if design.id == book.id { design.close(keep:false) }; shelf.delete(book.id); refocus() }
            Button("Abbrechen",role:.cancel) {}
        } message:{ _ in Text("Die Gestaltung geht verloren. Deine Fotos bleiben erhalten.") }
        .sheet(item:$noting,onDismiss:{focused=true}) { request in
            PhotoNotePanel(request:request,saved:{ u in
                PlaceNames.shared.renew(u); dates.renew(u); design.renewDate(u); search.renew()
            },close:{ noting=nil })
        }
        .sheet(isPresented:$newProject,onDismiss:{focused=true}) {
            NewProjectPanel(create:{ name in newProject=false; if let id=projects.create(name) { enter(.project(id)) } },close:{ newProject=false })
        }
        .sheet(isPresented:$sortingProjects,onDismiss:{
            // Der offene Ordner bleibt offen, also klappt das Projekt auf, zu dem er jetzt gehört.
            if let currentPath { openGroup=projects.group(of:.folder(currentPath)).key }
            focused=true
        }) {
            ProjectSortPanel(projects:projects,folders:sources.paths.map { .init(item:.folder($0),name:sources.name($0),help:$0) },tours:tours.tours.map { .init(item:.tour($0.id),name:$0.name,help:"") },books:shelf.books.map { .init(item:.book($0.id),name:$0.name,help:"") },close:{ sortingProjects=false })
        }
        .confirmationDialog("Projekt „\(removingProject?.name ?? "")“ auflösen?",isPresented:Binding(get:{ removingProject != nil },set:{ if !$0 { removingProject=nil } }),presenting:removingProject) { p in
            Button("Auflösen") { projects.remove(p.id); if openGroup == p.id.uuidString { openGroup=ProjectGroup.loose.key }; refocus() }
            Button("Abbrechen",role:.cancel) {}
        } message:{ _ in Text("Es wird nichts gelöscht. Fotos, Karten und Fotobücher stehen danach unter „Ohne Projekt“.") }
        .confirmationDialog("Projekt „\(farewell?.name ?? "")“ wirklich löschen?",isPresented:Binding(get:{ farewell != nil },set:{ if !$0 { farewell=nil } }),presenting:farewell) { p in
            Button("Projekt löschen",role:.destructive) { deleteProject(p.id) }
            Button("Abbrechen",role:.cancel) {}
        } message:{ p in Text(p.text) }
        .alert("Projekte",isPresented:Binding(get:{ projects.error != nil },set:{ if !$0 { projects.error=nil } })) { Button("OK") {} } message:{ Text(projects.error ?? "") }
        .sheet(isPresented:$newTour,onDismiss:{focused=true}) {
            NewTourPanel(create:{ name in newTour=false; if let id=tours.create(name) { openTour(id) } },close:{ newTour=false })
        }
        .sheet(item:$komoot,onDismiss:{focused=true}) { run in
            KomootPanel(loader:KomootLoader(shelf:tours,into:run.into),open:{ id in komoot=nil; openTour(id) },close:{ komoot=nil })
        }
        .confirmationDialog("Tour „\(deletingTour?.name ?? "")“ löschen?",isPresented:Binding(get:{ deletingTour != nil },set:{ if !$0 { deletingTour=nil } }),presenting:deletingTour) { t in
            Button("Löschen",role:.destructive) { if tour == t.id { show(section) }; tours.delete(t.id); refocus() }
            Button("Abbrechen",role:.cancel) {}
        } message:{ _ in Text("Kartenseiten dieser Tour in Fotobüchern bleiben dann leer. Deine GPX-Dateien bleiben erhalten.") }
        .alert("Karten",isPresented:Binding(get:{ tours.error != nil },set:{ if !$0 { tours.error=nil } })) { Button("OK") {} } message:{ Text(tours.error ?? "") }
        .confirmationDialog("Alle Seiten neu anordnen?",isPresented:$asksPropose) {
            Button("Neu anordnen") { design.propose(); refocus() }
            Button("Nach Aufnahmedatum") { design.reorderByDate(); refocus() }
            if canFollowPicks { Button("Reihenfolge aus „Ausgewählt“ übernehmen") { design.reorder(bookPaths(library.picks)); refocus() } }
            Button("Abbrechen",role:.cancel) {}
        } message:{ Text("Die App verteilt alle Fotos dieses Buchs neu, in der bisherigen oder einer anderen Reihenfolge. Deine bisherige Anordnung bekommst du mit „Rückgängig“ zurück, solange das Buch offen ist.") }
        .alert("Fotobuch",isPresented:Binding(get:{ shelf.error != nil },set:{ if !$0 { shelf.error=nil } })) { Button("OK") {} } message:{ Text(shelf.error ?? "") }
        .confirmationDialog("Änderungen an diesem Foto sichern?",isPresented:$editor.asking) {
            Button("Sichern",action:finishEditing)
            Button("Verwerfen",role:.destructive) { editor.close(); refocus() }
            Button("Weiter bearbeiten",role:.cancel) { refocus() }
        }
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.willTerminateNotification)) { _ in finishEditing(); design.flush() }
        .sheet(isPresented:$datePanel,onDismiss:{focused=true}) {
            DatePanel(dates:dates,photos:library.visibleFiles,picked:{ library.pickPositions[$0] != nil },accept:{ add($0); datePanel=false },close:{ datePanel=false })
        }
        .sheet(isPresented:$seriesPanel,onDismiss:{ if sense.ready { library.markTidied() }; focused=true }) {
            SeriesPanel(sense:sense,photos:library.visibleFiles,picked:{ library.pickPositions[$0] != nil },
                        add:{ u in add(u); seriesPanel=false; notice=(u.count == 1 ? "1 Foto" : "\(u.count) Fotos")+" zur Auswahl hinzugefügt" },drop:discardAll,close:{ seriesPanel=false })
        }
        .sheet(isPresented:$variantPanel,onDismiss:{focused=true}) {
            VariantPanel(library:library,photos:library.allowed(variants),accept:{ u in
                if library.pickPositions[u]==nil { library.toggle(u) }
                pinCursor(u); variantPanel=false
            })
        }
        .sheet(item:$pending) { pending in
            VStack(alignment:.leading,spacing:14) {
                Label("Mit "+pending.rawValue+" bewerten",systemImage:pending.icon).font(.title2.bold())
                Text(pending.model).font(.subheadline.monospaced()).foregroundStyle(.secondary)
                Picker("Fotos",selection:$scope) {
                    Text("Einzelfoto").tag("Einzelfoto"); Text("Auswahl").tag("Auswahl"); Text("Ordner").tag("Ordner")
                }.pickerStyle(.segmented)
                Text(pending == .local ? "Freigegebene Vorschauen werden auf diesem Mac mit LM Studio bewertet." : "Freigegebene Vorschauen werden an "+pending.rawValue+" gesendet. Es gelten die Kosten deines API-Projekts.")
                Text("Freigegebene Fotos: "+String(scopedFiles.count)).font(.headline)
                HStack { Spacer(); Button("Abbrechen") { self.pending=nil }.keyboardShortcut(.cancelAction)
                    Button("Bewertung starten") {
                        requested=scopedFiles; provider=pending; online=true; bookOrder=false; order = .ai
                        reviews.start(requested,provider:provider); sortFiles(); self.pending=nil; focused=true
                    }.keyboardShortcut(.defaultAction).disabled(scopedFiles.isEmpty)
                }
            }.padding(24).frame(width:410)
        }
        .sheet(isPresented:$help,onDismiss:{
            let cmd=queued;queued=nil;focused=true
            if let cmd { Task { @MainActor in await Task.yield();run(cmd) } }
        }) {
            CommandFinder(enabled:enabled,choose:{ cmd in queued=cmd;help=false },close:{ help=false })
        }
        .alert("Fotobuch",isPresented:Binding(get:{library.error != nil || reviews.message != nil},set:{if !$0 {library.error=nil; reviews.message=nil}})) { Button("OK") {} } message:{ Text(library.error ?? reviews.message ?? "") }
        .alert("Fotobuch",isPresented:Binding(get:{design.error != nil},set:{if !$0 {design.error=nil}})) { Button("OK") {} } message:{ Text(design.error ?? "") }
        .onAppear {
            focused=true
            for path in sources.paths { shelf.migrate(URL(fileURLWithPath:path,isDirectory:true),captions:showPlaces) }
            adopt()
            let args=CommandLine.arguments
            if let i=args.firstIndex(of:"--folder"),args.indices.contains(i+1) { open(URL(fileURLWithPath:args[i+1])) }
            else if let path=UserDefaults.standard.string(forKey:"lastImageFolder"), FileManager.default.fileExists(atPath:path) { open(URL(fileURLWithPath:path)) }
            // Wer schon Bücher hat, beginnt bei ihnen. Der letzte Ordner ist dahinter schon offen.
            if !args.contains("--folder"), !shelf.books.isEmpty { wall=true }
        }
    }
}
/// Kleine Glasfläche am unteren Rand der Fotos.
/// Kopierte Änderungen, die gleich in alle ausgewählten Fotos kommen.
struct PasteRequest {
    let photos:[URL], changed:Int, replaced:Int
    var text:String {
        var s="Licht, Farben und Filter ändern sich in "+(changed == 1 ? "1 Foto." : "\(changed) Fotos.")
        if replaced == 1 { s+=" 1 Foto davon hast du schon selbst angepasst, das wird ersetzt." }
        if replaced > 1 { s+=" \(replaced) davon hast du schon selbst angepasst, das wird ersetzt." }
        return s+" Ausschnitt und Drehung bleiben bei jedem Foto. Mit ⌘Z nimmst du alles auf einmal zurück, solange die App offen ist."
    }
}
/// Nachfrage vor dem Einsetzen in alle ausgewählten Fotos und ⌘Z danach.
struct PasteAll: ViewModifier {
    @Binding var request: PasteRequest?
    let undo: (()->Void)?, paste: ([URL])->Void, leave: ()->Void
    func body(content: Content) -> some View {
        content.onCommand(Selector(("undo:")),perform:undo)
            .confirmationDialog("Änderungen in alle \(request?.photos.count ?? 0) ausgewählten Fotos einsetzen?",isPresented:Binding(get:{ request != nil },set:{ if !$0 { request=nil } }),presenting:request) { r in
                Button("Einsetzen") { request=nil; paste(r.photos) }
                Button("Abbrechen",role:.cancel) { request=nil; leave() }
            } message:{ Text($0.text) }
    }
}
struct StatusPill: ViewModifier {
    func body(content: Content) -> some View { content.padding(.horizontal,14).frame(minHeight:30).onGlass(Capsule()) }
}
/// Verschiebt Bilder schon beim Überfahren, so wie in der Fotos-App.
/// Wo die Karten gerade liegen. Bewusst nicht beobachtet, damit das Merken nichts neu zeichnet.
final class CardFrames { var rects=[URL:CGRect]() }
@main struct FotobuchApp: App {
    var body: some Scene {
        Window("Fotobuch",id:"studio") { Workspace() }.defaultSize(width:1240,height:800)
            .commands { AppMenus() }
        Settings { ProviderSettings() }
    }
}
