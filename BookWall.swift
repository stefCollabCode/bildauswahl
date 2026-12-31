import SwiftUI

// Alle Fotobücher auf einen Blick, mit ihrem Cover und nach Projekten geordnet.

/// Die Vorderseite eines Buchs als kleines Bild.
struct BookFace: Sendable {
    var image: CGImage?, pages = 0, cover = false
    /// Breite geteilt durch Höhe der Vorderseite.
    var ratio = 1.3
    /// Fein genug für die größte Darstellung auf einem Retina-Bildschirm.
    static let dpi = 60.0

    private static let known: NSCache<NSString, CGImage> = { let c = NSCache<NSString, CGImage>(); c.totalCostLimit = 48*1024*1024; return c }()

    @MainActor static func load(_ book: BookLayout) async -> BookFace {
        let format = BookFormat.find(book.format) ?? BookFormat.all[0], shape = CoverShape(format, pages: book.pages.count)
        let front = shape?.front0 ?? format.trim
        var face = BookFace(pages: book.pages.count, cover: book.cover != nil, ratio: front.width/front.height)
        // Ohne Cover steht hier das erste Foto des Buchs.
        let first = book.pages.lazy.flatMap(\.photos).compactMap { $0?.file }.first ?? book.album.first
        let files = book.cover.map { $0.photos.compactMap { $0?.file } } ?? first.map { [$0] } ?? []
        var edits = [URL: PhotoEdit]()
        for url in files.map(BookPhoto.url) { try? EditStore.shared.prepare(url.deletingLastPathComponent()); edits[url] = EditStore.shared[url] }
        let look = book.cover.flatMap { try? JSONEncoder().encode($0) }?.base64EncodedString() ?? first ?? ""
        let key = (look + "|\(front)|" + files.map(BookPhoto.url).map { PreviewMemory.key($0, 0, edits[$0]?.key ?? "") as String }.joined(separator: "|")) as NSString
        if let ready = known.object(forKey: key) { face.image = ready; return face }
        let cover = book.cover, changes = edits
        let image = await Loading.run(files.first.map(BookPhoto.url) ?? URL(fileURLWithPath: "/")) { () -> CGImage? in
            if let cover, let shape {
                // Fehlt ein Foto, bleibt die Vorderseite wenigstens mit Farbe und Titel zu sehen.
                var plain = cover; plain.photos = plain.photos.map { _ in nil }
                let whole = (try? BookPrint.render(cover, shape, edits: changes, dpi: dpi)) ?? (try? BookPrint.render(plain, shape, edits: [:], dpi: dpi)), k = dpi/25.4
                return whole?.cropping(to: CGRect(x: front.minX*k, y: front.minY*k, width: front.width*k, height: front.height*k))
            }
            guard let url = first.map(BookPhoto.url) else { return nil }
            return preview(url, pixels: 800).flatMap { Darkroom.render($0, changes[url] ?? PhotoEdit()) }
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
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 180, maximum: 240), spacing: 28, alignment: .bottom)], alignment: .leading, spacing: 28) {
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
                front.aspectRatio(face?.ratio ?? 1.3, contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 3))
                    .overlay { RoundedRectangle(cornerRadius: 3).strokeBorder(.primary.opacity(0.12), lineWidth: 0.5) }
                    .shadow(color: .black.opacity(over ? 0.35 : 0.22), radius: over ? 10 : 5, x: 0, y: over ? 6 : 3)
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
    private var front: some View {
        ZStack {
            Rectangle().fill(Color(nsColor: .controlBackgroundColor))
            if let image = face?.image { Color.clear.overlay { Image(decorative: image, scale: 1).resizable().scaledToFill() }.clipped() }
            else if face != nil { Image(systemName: "book.closed").font(.largeTitle).foregroundStyle(.tertiary) }
            // Die Rille neben dem Buchrücken macht aus dem Bild ein Buch.
            HStack(spacing: 0) {
                LinearGradient(stops: [.init(color: .white.opacity(0.25), location: 0), .init(color: .black.opacity(0.05), location: 0.45), .init(color: .black.opacity(0.28), location: 0.8), .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing).frame(width: 11)
                Spacer(minLength: 0)
            }
        }
    }
}
