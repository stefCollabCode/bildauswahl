import CoreImage
import ImageIO
import Vision

// Was auf einem Foto zu sehen ist und wie scharf es ist. Alles wird auf diesem Mac berechnet, nichts verlässt ihn.

/// Ergebnis für ein Foto.
struct PhotoLook: Codable, Equatable, Sendable {
    var modified: Date?, size: Int?
    /// Bezeichnungen von Apple Vision, zum Beispiel „beach“. Die deutschen Wörter dazu stehen in `PhotoWords`.
    var labels = [String]()
    /// 0 ist völlig verwischt, 1 gestochen scharf. Gemessen wird dort, wo das Foto am schärfsten ist, denn ein weicher Hintergrund ist oft gewollt.
    var sharp = 1.0
    /// Erkannte Gesichter, davon mit geschlossenen Augen, und wie gut sie getroffen sind.
    var faces = 0, shut = 0
    var portrait: Double?
    /// Merkmale zum Vergleichen: Je kleiner der Abstand zweier Fotos, desto ähnlicher sehen sie aus.
    var marks = [Float]()
    var date: Date?

    /// Darunter gilt ein Foto als vielleicht unscharf.
    static let soft = 0.45
    var blurry: Bool { sharp < Self.soft }
    func distance(_ other: PhotoLook) -> Double {
        guard !marks.isEmpty, marks.count == other.marks.count else { return .infinity }
        var sum: Float = 0
        for i in marks.indices { let d = marks[i] - other.marks[i]; sum += d*d }
        return Double(sum).squareRoot()
    }

    /// Liest ein Foto. nil, wenn die Datei nicht lesbar ist.
    static func read(_ url: URL) -> PhotoLook? {
        guard let image = preview(url, pixels: 1280) else { return nil }
        var look = PhotoLook(); look.date = captureDate(url)
        look.see(image)
        return look
    }
    mutating func see(_ image: CGImage) {
        let sort = VNClassifyImageRequest(), print = VNGenerateImageFeaturePrintRequest(), quality = VNDetectFaceCaptureQualityRequest()
        let handler = VNImageRequestHandler(cgImage: image)
        // Einzeln, damit ein Fehler die übrigen Ergebnisse nicht verwirft.
        for request in [sort, quality] as [VNRequest] { try? handler.perform([request]) }
        // Der Vergleich sieht nur eine winzige Fassung. Darauf fällt nicht auf, ob ein Foto unscharf ist, sonst fände es seine scharfen Geschwister nicht.
        if let tiny = Self.shrunk(image, 128) { try? VNImageRequestHandler(cgImage: tiny).perform([print]) }
        labels = (sort.results ?? []).filter { $0.hasMinimumRecall(0.01, forPrecision: 0.8) }.map(\.identifier)
        if let found = print.results?.first, found.elementType == .float {
            marks = found.data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        }
        // Winzige Gesichter im Hintergrund entscheiden nicht, welches Foto das beste ist.
        let near = (quality.results ?? []).filter { $0.boundingBox.height > 0.06 }
        faces = near.count
        let grades = near.compactMap { $0.faceCaptureQuality.map(Double.init) }
        portrait = grades.isEmpty ? nil : grades.reduce(0, +)/Double(grades.count)
        if faces > 0 { shut = Self.shutEyes(image) }
        sharp = Self.sharpness(image, near.map(\.boundingBox))
    }
    private static func shrunk(_ image: CGImage, _ side: Double) -> CGImage? {
        let k = min(1, side/Double(max(image.width, image.height))), w = max(1, Int(Double(image.width)*k)), h = max(1, Int(Double(image.height)*k))
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        c.interpolationQuality = .high; c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h)); return c.makeImage()
    }
    /// Gesichter mit zwei geschlossenen Augen.
    private static func shutEyes(_ image: CGImage) -> Int {
        guard let detector = CIDetector(ofType: CIDetectorTypeFace, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]) else { return 0 }
        let found = detector.features(in: CIImage(cgImage: image), options: [CIDetectorEyeBlink: true]).compactMap { $0 as? CIFaceFeature }
        return found.filter { $0.hasLeftEyePosition && $0.hasRightEyePosition && $0.leftEyeClosed && $0.rightEyeClosed && $0.bounds.height > Double(image.height)*0.06 }.count
    }
    /// Zeichnet das Foto noch einmal weicher und schaut, wie viel dabei verloren geht. Scharfe Kanten verlieren viel, verwischte fast nichts.
    /// Mit Gesichtern zählen nur sie. Zurück kommt das Ergebnis der schärfsten Kacheln in der weichsten Richtung, denn verwackelte Fotos sind oft nur in einer davon weich.
    static func sharpness(_ image: CGImage, _ faces: [CGRect] = []) -> Double {
        var result = [Double?](repeating: nil, count: 4), wide = 1280.0, part = 1.0
        // Zeigt eine Richtung keine Kanten, kann sie ganz verwischt sein. Dann tauchen in einer kleineren Fassung wieder welche auf.
        // Fehlen sie auch dort, ist wirklich nichts da, etwa bei einem glatten Himmel mit Horizont.
        while wide > 300, result.contains(nil) {
            let now = edges(image, faces, wide: wide)
            if !faces.isEmpty, now.allSatisfy({ $0 == nil }), wide == 1280 { return sharpness(image) }
            for i in result.indices where result[i] == nil { result[i] = now[i].map { $0*part } }
            wide /= 2; part /= 2
        }
        return result.compactMap { $0 }.min() ?? 1
    }
    /// Schärfe waagerecht, senkrecht und in beiden Diagonalen; nil, wo es zu wenige Kanten gibt.
    private static func edges(_ image: CGImage, _ faces: [CGRect], wide: Double) -> [Double?] {
        let k = min(1, wide/Double(max(image.width, image.height))), w = max(16, Int(Double(image.width)*k)), h = max(16, Int(Double(image.height)*k))
        var raw = [UInt8](repeating: 0, count: w*h)
        guard let c = CGContext(data: &raw, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return [1, 1, 1, 1] }
        c.interpolationQuality = .high; c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        let tile = 64, steps = [1, w, w + 1, w - 1]
        var found = [[Double]](repeating: [], count: 4)
        raw.withUnsafeBufferPointer { p in
            var y = 0
            while y + tile <= h { defer { y += tile }
                var x = 0
                while x + tile <= w { defer { x += tile }
                    if !faces.isEmpty {
                        // Vision zählt von unten, das Bild im Speicher von oben.
                        let at = CGPoint(x: (Double(x) + Double(tile)/2)/Double(w), y: 1 - (Double(y) + Double(tile)/2)/Double(h))
                        guard faces.contains(where: { $0.insetBy(dx: -0.02, dy: -0.02).contains(at) }) else { continue }
                    }
                    for (n, step) in steps.enumerated() {
                        var plain = 0, lost = 0
                        for yy in stride(from: max(y, 5), to: min(y + tile, h - 5), by: 2) { for xx in max(x, 5)..<min(x + tile, w - 5) {
                            let i = yy*w + xx
                            func smooth(_ i: Int) -> Int { var s = 0; for n in -4...4 { s += Int(p[i + n*step]) }; return s/9 }
                            let d = abs(Int(p[i]) - Int(p[i - step])); guard d > 2 else { continue }
                            plain += d; lost += max(0, d - abs(smooth(i) - smooth(i - step)))
                        } }
                        // Fast leere Flächen wie der Himmel sagen nichts aus.
                        if plain > tile*tile/2 { found[n].append(Double(lost)/Double(plain)) }
                    }
                }
            }
        }
        return found.map { all in
            guard all.count >= (faces.isEmpty ? 4 : 1) else { return nil }
            let top = all.sorted(by: >).prefix(max(1, all.count/10)); return top.reduce(0, +)/Double(top.count)
        }
    }
}
