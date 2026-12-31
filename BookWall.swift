import SwiftUI

// Alle Fotobücher auf einen Blick, als quadratische Kacheln mit ihrem Coverfoto und nach Projekten geordnet.

/// Das Coverfoto eines Buchs als quadratisches Bild, ohne Titel und Rand.
struct BookFace: Sendable {
    var image: CGImage?, pages = 0
    /// Kantenlänge in Bildpunkten, fein genug für die größte Kachel auf einem Retina-Bildschirm.
    static let side = 480

    private static let known: NSCache<NSString, CGImage> = { let c = NSCache<NSString, CGImage>(); c.totalCostLimit = 48*1024*1024; return c }()

    /// Fotos in der Reihenfolge, in der sie für die Kachel infrage kommen: vorne auf dem Cover, sonst auf dem Cover, dann das erste im Buch.
    static func candidates(_ book: BookLayout) -> [BookPhoto] {
        var result = [BookPhoto]()
        if let cover = book.cover, let shape = CoverShape(BookFormat.find(book.format) ?? BookFormat.all[0], pages: book.pages.count) {
            func seen(_ area: CGRect) -> Double { let i = area.intersection(shape.front0); return i.isNull ? 0 : i.width*i.height }
            result = cover.frames(shape).sorted { (seen($0.value), -$0.key) > (seen($1.value), -$1.key) }.compactMap { cover.shown($0.key) }
        }
        if let first = book.pages.lazy.flatMap(\.photos).compactMap({ $0 }).first ?? book.album.first.map({ BookPhoto(file: $0) }) { result.append(first) }
        return result
    }
    /// Schneidet ein Quadrat aus, an der Stelle und in der Vergrößerung, die im Buch gewählt sind. Verzerrt wird nichts.
    static func square(_ image: CGImage, _ photo: BookPhoto) -> CGImage? {
        let w = Double(image.width), h = Double(image.height), crop = photo.crop(image: w/h, slot: 1), edge = min(crop.width*w, crop.height*h)
        let side = min(Self.side, Int(edge)), k = Double(side)/edge
        guard side > 0, let c = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        c.interpolationQuality = .high
        // Der Ausschnitt zählt von oben, die Zeichenfläche von unten.
        c.draw(image, in: CGRect(x: -crop.minX*w*k, y: -(1 - crop.maxY)*h*k, width: w*k, height: h*k))
        return c.makeImage()
    }

    @MainActor static func load(_ book: BookLayout) async -> BookFace {
        var face = BookFace(pages: book.pages.count)
        let photos = candidates(book)
        guard let first = photos.first else { return face }
        var edits = [URL: PhotoEdit]()
        for url in photos.map({ BookPhoto.url($0.file) }) { try? EditStore.shared.prepare(url.deletingLastPathComponent()); edits[url] = EditStore.shared[url] }
        let key = photos.map { p in let url = BookPhoto.url(p.file); return "\(PreviewMemory.key(url, 0, edits[url]?.key ?? ""))|\(p.x)|\(p.y)|\(p.zoom)" }.joined(separator: "|") as NSString
        if let ready = known.object(forKey: key) { face.image = ready; return face }
        let changes = edits
        let image = await Loading.run(BookPhoto.url(first.file)) { () -> CGImage? in
            // Fehlt ein Foto, kommt das nächste dran.
            for photo in photos {
                let url = BookPhoto.url(photo.file)
                if let raw = preview(url, pixels: 1600), let done = Darkroom.render(raw, changes[url] ?? PhotoEdit()), let tile = square(done, photo) { return tile }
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
            LazyVStack(alignment: .leading, spacing: 32) {
                ForEach(parts) { part in
                    VStack(alignment: .leading, spacing: 16) {
                        // Ohne Projekte genügt der Titel des Fensters.
                        if !part.title.isEmpty { Text(part.title).font(.title2.bold()).accessibilityAddTraits(.isHeader) }
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 180, maximum: 240), spacing: 24, alignment: .top)], alignment: .leading, spacing: 28) {
                            ForEach(part.books) { book in BookCell(shelf: shelf, book: book) { open(book.id) }.contextMenu { menu(book) } }
                        }
                    }
                }
            }.padding(28).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct BookCell: View {
    let shelf: BookShelf, book: BookShelf.Info
    let open: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    @State private var face: BookFace?
    @State private var over = false
    private var facts: String {
        let photos = book.count == 1 ? "1 Foto" : "\(book.count) Fotos"
        guard let face, face.pages > 0 else { return photos }
        return (face.pages == 1 ? "1 Seite" : "\(face.pages) Seiten") + " · " + photos
    }
    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 10) {
                tile.aspectRatio(1, contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay { RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(.primary.opacity(0.12), lineWidth: 0.5) }
                    .shadow(color: .black.opacity(over ? 0.28 : 0.12), radius: over ? 9 : 3, x: 0, y: over ? 5 : 1)
                    .offset(y: over && !reducedMotion ? -3 : 0)
                VStack(alignment: .leading, spacing: 2) {
                    Text(book.name).font(.headline).lineLimit(1).truncationMode(.tail)
                    Text(facts).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                }
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).help("„\(book.name)“ öffnen").accessibilityElement(children: .ignore).accessibilityAddTraits(.isButton).accessibilityLabel("Fotobuch \(book.name), \(facts)").accessibilityAction(.default, open)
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
