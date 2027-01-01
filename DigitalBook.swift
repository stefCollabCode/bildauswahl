import AppKit
import SwiftUI
import UniformTypeIdentifiers

// Das Fotobuch zum Ansehen ohne die App: eine PDF-Datei mit Cover und Doppelseiten, wie man sie im gedruckten Buch aufschlägt.

enum DigitalBook {
    /// Reicht für scharfe Fotos auf großen Bildschirmen, ohne dass die Datei zu groß zum Verschicken wird.
    static let dpi = 150.0, quality = 0.85
    /// Seiten, die zusammen zu sehen sind, von 0 an gezählt. Seite 1 liegt allein, danach immer zwei.
    static func spreads(_ pages: Int) -> [[Int]] { pages == 0 ? [] : [[0]] + stride(from: 1, to: pages, by: 2).map { $0 + 1 < pages ? [$0, $0 + 1] : [$0] } }
    static func name(_ book: BookLayout) -> String { book.name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-") + ".pdf" }

    /// Erst wenn alles fertig ist, liegt die Datei am Ziel. Eine vorhandene wird dann ersetzt, das hat das Speichern-Fenster schon gefragt.
    static func write(_ book: BookLayout, to target: URL, edits: [URL: PhotoEdit], labels: [URL: Place], maps: [UUID: PreparedMap] = [:], tables: [UUID: StageTable] = [:], progress: (Int) -> Void = { _ in }) throws {
        guard let format = BookFormat.find(book.format) else { throw ReviewError("Dieses Buchformat kennt die App nicht.") }
        let fm = FileManager.default, stage = target.deletingLastPathComponent().appendingPathComponent(".bildauswahl-" + UUID().uuidString + ".pdf")
        defer { try? fm.removeItem(at: stage) }
        let failed = ReviewError("Das digitale Fotobuch konnte nicht gespeichert werden. Ist genug Speicherplatz frei?")
        guard let pdf = CGContext(stage as CFURL, mediaBox: nil, [kCGPDFContextTitle: book.name, kCGPDFContextCreator: "Fotobuch"] as CFDictionary) else { throw failed }
        var count = 0
        let cover = book.cover.flatMap { c in CoverShape(format, pages: book.pages.count).map { (c, $0) } }
        let wrap = try cover.map { try BookPrint.render($0.0, $0.1, edits: edits) }
        func side(_ area: KeyPath<CoverShape, CGRect>) throws { if let wrap, let shape = cover?.1 { try add([(wrap, shape.whole.size, shape[keyPath: area])], to: pdf) } }
        try side(\.front0)
        if wrap != nil { count += 1; progress(count) }
        let draw = BookPrint.renderer(book, format, edits: edits, labels: labels, maps: maps, tables: tables)
        for spread in spreads(book.pages.count) {
            try autoreleasepool {
                let images = try spread.map { i in try Task.checkCancellation(); let image = try draw(book.pages[i]); count += 1; progress(count); return image }
                try add(images.map { ($0, format.page.size, format.trim) }, to: pdf)
            }
        }
        try Task.checkCancellation()
        try side(\.back0)
        pdf.closePDF()
        guard CGPDFDocument(stage as CFURL)?.numberOfPages ?? 0 > 0 else { throw failed }
        if fm.fileExists(atPath: target.path) { _ = try fm.replaceItemAt(target, withItemAt: stage) } else { try fm.moveItem(at: stage, to: target) }
    }

    /// Setzt beschnittene Seiten nebeneinander auf eine PDF-Seite. `whole` ist die Größe des Bildes in Millimetern, `part` der sichtbare Teil davon.
    private static func add(_ pages: [(image: CGImage, whole: CGSize, part: CGRect)], to pdf: CGContext) throws {
        let k = dpi/25.4, size = pages[0].part.size, w = Int((size.width*k).rounded()), h = Int((size.height*k).rounded()), failed = ReviewError("Eine Seite des digitalen Fotobuchs konnte nicht erstellt werden.")
        guard let c = CGContext(data: nil, width: w*pages.count, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw failed }
        c.interpolationQuality = .high
        let x = Double(w)/size.width, y = Double(h)/size.height
        for (i, page) in pages.enumerated() {
            c.saveGState(); c.clip(to: CGRect(x: i*w, y: 0, width: w, height: h))
            c.draw(page.image, in: CGRect(x: Double(i*w) - page.part.minX*x, y: -(page.whole.height - page.part.maxY)*y, width: page.whole.width*x, height: page.whole.height*y))
            c.restoreGState()
        }
        // Ein zarter Schatten zeigt, wo sich zwei Seiten treffen. Sonst wirken sie wie ein einziges breites Blatt.
        if pages.count == 2, let fold = CGGradient(colorsSpace: nil, colors: [0, 0.11, 0].map { CGColor(gray: 0, alpha: $0) } as CFArray, locations: [0, 0.5, 1]) {
            let near = 6*k; c.saveGState(); c.clip(to: CGRect(x: Double(w) - near, y: 0, width: 2*near, height: Double(h)))
            c.drawLinearGradient(fold, start: CGPoint(x: Double(w) - near, y: 0), end: CGPoint(x: Double(w) + near, y: 0), options: []); c.restoreGState()
        }
        // Als JPEG eingebettet bleibt die Datei klein. Aufnahmeort und andere Angaben der Fotos stehen nicht darin.
        let data = NSMutableData()
        guard let image = c.makeImage(), let output = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { throw failed }
        CGImageDestinationAddImage(output, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(output), let source = CGDataProvider(data: data), let small = CGImage(jpegDataProviderSource: source, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { throw failed }
        var box = CGRect(x: 0, y: 0, width: size.width*Double(pages.count)*72/25.4, height: size.height*72/25.4)
        pdf.beginPage(mediaBox: &box); pdf.draw(small, in: box); pdf.endPage()
    }
}

/// Ein digitales Fotobuch ist gespeichert.
struct DigitalFile: Identifiable {
    let id = UUID()
    let name: String, url: URL
    var size: String { ((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? nil).map { Int64($0).formatted(.byteCount(style: .file).locale(Locale(identifier: "de_DE"))) } ?? "" }
}

struct DigitalPanel: View {
    let file: DigitalFile
    let open: () -> Void, show: () -> Void, close: () -> Void
    @State private var image: NSImage?
    var body: some View {
        VStack(spacing: 16) {
            Group { if let image { Image(nsImage: image).resizable().scaledToFit().shadow(color: .black.opacity(0.3), radius: 6, y: 3) } else { Color.clear } }.frame(width: 340, height: 170).accessibilityHidden(true)
            VStack(spacing: 4) {
                Text("Dein digitales Fotobuch ist fertig!").font(.title2.bold()).multilineTextAlignment(.center).accessibilityAddTraits(.isHeader)
                Text([file.url.lastPathComponent, file.size].filter { !$0.isEmpty }.joined(separator: " · ")).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Text("Die PDF-Datei öffnet sich ohne diese App auf jedem Mac, PC, Handy und Tablet. Du kannst sie verschicken oder auf einen USB-Stick legen.").font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Schließen", action: close).keyboardShortcut(.cancelAction)
                Spacer()
                ShareLink(item: file.url) { Text("Teilen …") }.help("Zum Beispiel per AirDrop, Mail oder Nachrichten verschicken")
                Button("Im Finder zeigen", action: show)
                Button("Ansehen", action: open).keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width: 460)
        .task { image = NSImage(contentsOf: file.url) }
    }
}
