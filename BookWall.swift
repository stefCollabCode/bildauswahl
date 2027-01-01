import SwiftUI

// Alle Fotobücher auf einen Blick, als quadratische Kacheln mit ihrem Coverfoto und nach Projekten geordnet.

/// Das Coverfoto eines Buchs als quadratisches Bild, ohne Titel und Rand.
struct BookFace: Sendable {
    var image: CGImage?, pages = 0
    /// Kantenlänge in Bildpunkten, fein genug für die größte Kachel auf einem Retina-Bildschirm.
    static let side = 480

    private static let known: NSCache<NSString, CGImage> = { let c = NSCache<NSString, CGImage>(); c.totalCostLimit = 48*1024*1024; return c }()

    /// Fotos in der Reihenfolge, in der sie für die Kachel infrage kommen: vorne auf dem Cover, sonst auf dem Cover, dann das erste im Buch.
    /// `slot` ist die Form des Felds auf dem Cover, Breite durch Höhe.
    static func candidates(_ book: BookLayout) -> [(photo: BookPhoto, slot: Double)] {
        var result = [(photo: BookPhoto, slot: Double)]()
        if let cover = book.cover, let shape = CoverShape(BookFormat.find(book.format) ?? BookFormat.all[0], pages: book.pages.count) {
            func seen(_ area: CGRect) -> Double { let i = area.intersection(shape.front0); return i.isNull ? 0 : i.width*i.height }
            result = cover.frames(shape).sorted { (seen($0.value), -$0.key) > (seen($1.value), -$1.key) }.compactMap { i, area in cover.shown(i).map { ($0, area.width/area.height) } }
        }
        if let first = book.pages.lazy.flatMap(\.photos).compactMap({ $0 }).first ?? book.album.first.map({ BookPhoto(file: $0) }) { result.append((BookPhoto(file: first.file), 1)) }
        return result
    }
    /// Der Teil des Fotos, aus dem das Quadrat kommt: das ganze Foto oder, wenn der Ausschnitt auf dem Cover von Hand gewählt ist, nur dieser. In Bildpunkten von oben links.
    static func source(_ size: CGSize, _ photo: BookPhoto, slot: Double) -> CGRect {
        let whole = CGRect(origin: .zero, size: size)
        guard photo.x != 0.5 || photo.y != 0.5 || photo.zoom != 1 else { return whole }
        let c = photo.crop(image: size.width/size.height, slot: photo.shape ?? slot)
        return CGRect(x: c.minX*size.width, y: c.minY*size.height, width: c.width*size.width, height: c.height*size.height).integral.intersection(whole)
    }
    /// Schneidet ein Quadrat so aus, dass Gesichter, Menschen, Tiere und Auffälliges gut darin liegen. Verzerrt wird nichts.
    static func square(_ image: CGImage, _ photo: BookPhoto, slot: Double) -> CGImage? {
        guard let part = image.cropping(to: source(CGSize(width: image.width, height: image.height), photo, slot: slot)) else { return nil }
        let crop = SmartCrop.square(part), side = min(Self.side, Int(crop.width)), k = Double(side)/crop.width
        guard side > 0, let c = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        c.interpolationQuality = .high
        // Der Ausschnitt zählt von oben, die Zeichenfläche von unten.
        c.draw(part, in: CGRect(x: -crop.minX*k, y: -(Double(part.height) - crop.maxY)*k, width: Double(part.width)*k, height: Double(part.height)*k))
        return c.makeImage()
    }

    @MainActor static func load(_ book: BookLayout) async -> BookFace {
        var face = BookFace(pages: book.pages.count)
        let photos = candidates(book)
        guard let first = photos.first else { return face }
        var edits = [URL: PhotoEdit]()
        for url in photos.map({ BookPhoto.url($0.photo.file) }) { try? EditStore.shared.prepare(url.deletingLastPathComponent()); edits[url] = EditStore.shared[url] }
        let key = photos.map { p, slot in let url = BookPhoto.url(p.file); return "\(PreviewMemory.key(url, 0, edits[url]?.key ?? ""))|\(p.x)|\(p.y)|\(p.zoom)|\(p.shape ?? slot)" }.joined(separator: "|") as NSString
        if let ready = known.object(forKey: key) { face.image = ready; return face }
        let changes = edits
        let image = await Loading.run(BookPhoto.url(first.photo.file)) { () -> CGImage? in
            // Fehlt ein Foto, kommt das nächste dran.
            for (photo, slot) in photos {
                let url = BookPhoto.url(photo.file)
                if let raw = preview(url, pixels: 1600), let done = Darkroom.render(raw, changes[url] ?? PhotoEdit()), let tile = square(done, photo, slot: slot) { return tile }
            }
            return nil
        }
        if let image { known.setObject(image, forKey: key, cost: image.bytesPerRow*image.height) }
        face.image = image; return face
    }
}

struct BookWall<Items: View>: View {
    struct Part: Identifiable { let id: String, title: String, books: [BookShelf.Info] }
    let shelf: BookShelf, parts: [Part]
    let open: (UUID) -> Void
    /// Dieselben Befehle wie in der Seitenleiste.
    @ViewBuilder let menu: (BookShelf.Info) -> Items
    var body: some View {
        ScrollView {
            // Alle Bücher in einem Raster, Projekt für Projekt. Eine neue Zeile beginnt erst, wenn die alte voll ist.
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 180, maximum: 240), spacing: 24, alignment: .top)], alignment: .leading, spacing: 28) {
                ForEach(parts) { part in
                    ForEach(part.books) { book in BookCell(shelf: shelf, book: book, project: part.title) { open(book.id) }.contextMenu { menu(book) } }
                }
            }.padding(28).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct BookCell: View {
    let shelf: BookShelf, book: BookShelf.Info
    /// Name des Projekts, leer ohne Projekte.
    var project = ""
    let open: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    @State private var face: BookFace?
    @State private var over = false
    /// Heißt das Buch wie sein Projekt, genügt der Name einmal.
    private var place: String { project == book.name ? "" : project }
    private var facts: String {
        let photos = book.count == 1 ? "1 Foto" : "\(book.count) Fotos"
        guard let face, face.pages > 0 else { return photos }
        return (face.pages == 1 ? "1 Seite" : "\(face.pages) Seiten") + " · " + photos
    }
    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 10) {
                tile.aspectRatio(1, contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.primary.opacity(0.12), lineWidth: 0.5) }
                    .shadow(color: .black.opacity(over ? 0.28 : 0.12), radius: over ? 9 : 3, x: 0, y: over ? 5 : 1)
                    .offset(y: over && !reducedMotion ? -3 : 0)
                VStack(alignment: .leading, spacing: 2) {
                    Text(book.name).font(.headline).lineLimit(1).truncationMode(.tail)
                    if !place.isEmpty { Text(place).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail) }
                    Text(facts).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                }
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).help("„\(book.name)“ öffnen").accessibilityElement(children: .ignore).accessibilityAddTraits(.isButton).accessibilityLabel("Fotobuch \(book.name), " + (place.isEmpty ? "" : place + ", ") + facts).accessibilityAction(.default, open)
        .onHover { inside in withAnimation(reducedMotion ? nil : .easeOut(duration: 0.15)) { over = inside } }
        .task(id: book) { if let saved = try? shelf.read(book.id) { let next = await BookFace.load(saved); if !Task.isCancelled { face = next } } }
    }
    private var tile: some View {
        ZStack {
            Rectangle().fill(Color(nsColor: .controlBackgroundColor))
            if let image = face?.image { Image(decorative: image, scale: 1).resizable().interpolation(.high).scaledToFill() }
            else if face != nil { Image(systemName: "book.closed").font(.largeTitle).foregroundStyle(.tertiary) }
        }
    }
}
