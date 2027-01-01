import CoreImage
import CoreImage.CIFilterBuiltins
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

// Bildbearbeitung ohne Fenster: Einstellungen, Berechnung, Speichern und Export.
// Die Originaldatei wird nie verändert. Gespeichert werden nur die Einstellungen.

/// Alle Regler. Die Namen und ihre Reihenfolge folgen der Fotos-App.
enum Knob: String, Codable, CaseIterable, Sendable {
    case brilliance, exposure, highlights, shadows, brightness, contrast, blackPoint
    case saturation, vibrance, cast
    case bwIntensity, bwNeutrals, bwTone, bwGrain
    case temperature, tint
    case definition, noise, sharpen
    case vignette, vignetteRadius, vignetteSoftness
    case straighten, vertical = "pitch", horizontal = "yaw"

    var title: String {
        switch self {
        case .brilliance: return "Brillanz"
        case .exposure: return "Belichtung"
        case .highlights: return "Glanzlichter"
        case .shadows: return "Schatten"
        case .brightness: return "Helligkeit"
        case .contrast: return "Kontrast"
        case .blackPoint: return "Schwarzpunkt"
        case .saturation: return "Sättigung"
        case .vibrance: return "Lebendigkeit"
        case .cast: return "Farbstich"
        case .bwIntensity, .sharpen: return "Intensität"
        case .bwNeutrals: return "Neutralgrau"
        case .bwTone: return "Ton"
        case .bwGrain: return "Körnung"
        case .temperature: return "Temperatur"
        case .tint: return "Farbton"
        case .definition, .noise, .vignette: return "Stärke"
        case .vignetteRadius: return "Radius"
        case .vignetteSoftness: return "Weichheit"
        case .straighten: return "Begradigen"
        case .vertical: return "Vertikal"
        case .horizontal: return "Horizontal"
        }
    }
    var range: ClosedRange<Double> {
        switch self {
        case .bwGrain, .definition, .noise, .sharpen, .vignetteRadius, .vignetteSoftness: return 0...1
        case .straighten: return -45...45
        case .vertical, .horizontal: return -30...30
        default: return -1...1
        }
    }
    var standard: Double { self == .vignetteRadius || self == .vignetteSoftness ? 0.5 : 0 }
}

enum Look: String, Codable, CaseIterable, Sendable {
    case none, vivid, vividWarm, vividCool, dramatic, dramaticWarm, dramaticCool, mono, silver, noir
    var title: String {
        switch self {
        case .none: return "Original"
        case .vivid: return "Strahlend"
        case .vividWarm: return "Strahlend warm"
        case .vividCool: return "Strahlend kalt"
        case .dramatic: return "Dramatisch"
        case .dramaticWarm: return "Dramatisch warm"
        case .dramaticCool: return "Dramatisch kalt"
        case .mono: return "S/W hell"
        case .silver: return "Silbertöne"
        case .noir: return "S/W dunkel"
        }
    }
}

struct PhotoEdit: Codable, Equatable, Sendable {
    static let full = CGRect(x: 0, y: 0, width: 1, height: 1)
    private var values = [String: Double]()
    /// Frühere unsichtbare Automatik; nur noch für damals gesicherte Bearbeitungen.
    var enhance = false
    /// Gesetzt, solange der Zauberstab an ist: die Reglerwerte von davor.
    private(set) var before: [String: Double]?
    var blackWhite = false
    var look = Look.none
    /// Vierteldrehungen gegen den Uhrzeigersinn, danach wird gespiegelt.
    var quarter = 0
    var flipped = false
    /// Ausschnitt, Ursprung oben links. 0 bis 1 ist der Rahmen, der sich beim Kippen von selbst ergibt.
    /// Ist das Foto gekippt, darf der Ausschnitt darüber hinausgehen, soweit dort noch Foto ist.
    var crop = PhotoEdit.full

    subscript(_ knob: Knob) -> Double {
        get { values[knob.rawValue] ?? knob.standard }
        set {
            let value = min(max(newValue, knob.range.lowerBound), knob.range.upperBound)
            values[knob.rawValue] = abs(value - knob.standard) < 0.0005 ? nil : value
        }
    }
    var isNeutral: Bool { self == PhotoEdit() }
    var key: String {
        guard !isNeutral else { return "" }
        let encoder = JSONEncoder(); encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    /// Regler, die der Zauberstab einstellt.
    static let wand: [Knob] = [.exposure, .highlights, .shadows, .brightness, .contrast, .blackPoint, .saturation, .vibrance, .temperature, .tint]
    var wandOn: Bool { before != nil || enhance }
    mutating func wave(_ found: [Knob: Double]) {
        let old = values.filter { name, _ in Self.wand.contains { $0.rawValue == name } }
        for knob in Self.wand { self[knob] = found[knob] ?? 0 }
        before = old; enhance = false
    }
    mutating func unwave() {
        if let before { for knob in Self.wand { self[knob] = before[knob.rawValue] ?? 0 } }
        before = nil; enhance = false
    }

    mutating func rotateLeft() {
        // Gespiegelte Bilder drehen sich innerlich andersherum, damit es sichtbar immer nach links geht.
        quarter = (quarter + (flipped ? 3 : 1)) % 4
        crop = CGRect(x: crop.minY, y: 1 - crop.maxX, width: crop.height, height: crop.width)
        let v = self[.vertical], h = self[.horizontal]
        self[.horizontal] = v; self[.vertical] = -h
    }
    mutating func flip() {
        flipped.toggle()
        crop.origin.x = 1 - crop.maxX
        self[.straighten] = -self[.straighten]; self[.horizontal] = -self[.horizontal]
    }
    /// Übernimmt Farben und Licht, lässt aber Ausschnitt und Drehung dieses Bildes stehen.
    func pasting(_ other: PhotoEdit) -> PhotoEdit {
        var result = other
        result.quarter = quarter; result.flipped = flipped; result.crop = crop
        for knob in [Knob.straighten, .vertical, .horizontal] { result[knob] = self[knob] }
        return result
    }
}

extension PhotoEdit {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        values = try c.decode([String: Double].self, forKey: .values)
        enhance = try c.decode(Bool.self, forKey: .enhance)
        before = try c.decodeIfPresent([String: Double].self, forKey: .before)
        blackWhite = try c.decode(Bool.self, forKey: .blackWhite)
        look = try c.decode(Look.self, forKey: .look)
        quarter = try c.decode(Int.self, forKey: .quarter)
        flipped = try c.decode(Bool.self, forKey: .flipped)
        crop = try c.decode(CGRect.self, forKey: .crop)
        // Bis Dezember 2026 gingen die Regler von -1 bis 1 und kippten andersherum. Umrechnung für 4:3-Bilder.
        for (old, knob, size) in [("vertical", Knob.vertical, 0.4636), ("horizontal", Knob.horizontal, 0.6181)] {
            guard let v = values.removeValue(forKey: old) else { continue }
            self[knob] = -atan(0.3*v/(1 + 0.3*abs(v))/size) * 180/Double.pi
        }
    }
}

// MARK: Berechnung

enum Darkroom {
    static let context = CIContext(options: [.cacheIntermediates: false])

    private static func filter(_ name: String, _ image: CIImage, _ values: [String: Any]) -> CIImage {
        guard let f = CIFilter(name: name) else { return image }
        f.setValue(image, forKey: kCIInputImageKey)
        for (k, v) in values { f.setValue(v, forKey: k) }
        return f.outputImage ?? image
    }
    /// Filter mit Umkreis brauchen Rand; danach wieder auf die alte Größe.
    private static func spread(_ name: String, _ image: CIImage, _ values: [String: Any]) -> CIImage {
        filter(name, image.clampedToExtent(), values).cropped(to: image.extent)
    }
    private static func curve(_ image: CIImage, _ y: [Double], x: [Double] = [0, 0.25, 0.5, 0.75, 1]) -> CIImage {
        var values = [String: Any]()
        for i in 0..<5 { values["inputPoint\(i)"] = CIVector(x: x[i], y: min(max(y[i], 0), 1)) }
        return filter("CIToneCurve", image, values)
    }
    private static func contrast(_ image: CIImage, _ v: Double) -> CIImage { curve(image, [0, 0.25 - 0.1*v, 0.5, 0.75 + 0.1*v, 1]) }
    private static func saturation(_ image: CIImage, _ v: Double) -> CIImage { filter("CIColorControls", image, [kCIInputSaturationKey: v]) }
    private static func white(_ image: CIImage, warm: Double, tint: Double) -> CIImage {
        filter("CITemperatureAndTint", image, ["inputNeutral": CIVector(x: 6500 + warm*(warm > 0 ? 3500 : 2200), y: tint*60),
                                              "inputTargetNeutral": CIVector(x: 6500, y: 0)])
    }
    private static func atOrigin(_ image: CIImage) -> CIImage {
        image.transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
    }

    /// Ermittelt die Automatik immer an einer kleinen Fassung, damit Vorschau und Export gleich aussehen.
    private static func enhanced(_ image: CIImage) -> CIImage {
        let scale = min(1, 800 / max(image.extent.width, image.extent.height))
        let small = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        return small.autoAdjustmentFilters(options: [.redEye: false]).reduce(image) { current, f in
            f.setValue(current, forKey: kCIInputImageKey)
            return f.outputImage?.cropped(to: image.extent) ?? current
        }
    }

    /// Sucht Reglerwerte, mit denen das Bild möglichst so aussieht wie nach Apples automatischer Verbesserung.
    static func automatic(_ image: CGImage) -> [Knob: Double] {
        let small = atOrigin(CIImage(cgImage: reduced(image, to: 128)))
        let w = Int(small.extent.width), h = Int(small.extent.height)
        guard w > 0, h > 0 else { return [:] }
        func pixels(_ i: CIImage) -> [UInt8] {
            var out = [UInt8](repeating: 0, count: w*h*4)
            context.render(i, toBitmap: &out, rowBytes: w*4, bounds: CGRect(x: 0, y: 0, width: w, height: h), format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
            return out
        }
        let goal = pixels(enhanced(small))
        func cost(_ e: PhotoEdit) -> Double {
            let now = pixels(tones(small, e))
            var sum = 0
            for n in 0..<now.count where n % 4 != 3 { let d = Int(now[n]) - Int(goal[n]); sum += d*d }
            // Ein kleiner Aufschlag hält die Regler ruhig, wenn sie kaum etwas bringen.
            return Double(sum)/Double(w*h*3) + PhotoEdit.wand.reduce(0) { $0 + abs(e[$1]) }*0.6
        }
        var best = PhotoEdit(), lowest = cost(best)
        for step in [0.32, 0.16, 0.08, 0.04, 0.02] {
            for _ in 0..<3 {
                let start = lowest
                for knob in PhotoEdit.wand {
                    for way in [step, -step] {
                        var next = best; next[knob] += way
                        let value = cost(next)
                        if value < lowest { best = next; lowest = value; break }
                    }
                }
                if lowest == start { break }
            }
        }
        return Dictionary(uniqueKeysWithValues: PhotoEdit.wand.map { ($0, (best[$0]*100).rounded()/100) })
    }

    static func tones(_ input: CIImage, _ e: PhotoEdit) -> CIImage {
        var i = input
        let long = max(i.extent.width, i.extent.height)
        if e[.noise] > 0 { i = spread("CINoiseReduction", i, ["inputNoiseLevel": e[.noise]*0.06, "inputSharpness": 0.4]) }
        if e.enhance { i = enhanced(i) }
        if e[.temperature] != 0 || e[.tint] != 0 { i = white(i, warm: e[.temperature], tint: e[.tint]) }
        if e[.exposure] != 0 { i = filter("CIExposureAdjust", i, [kCIInputEVKey: e[.exposure]*2]) }
        let glow = e[.brilliance]
        let shadow = e[.shadows]*0.8 + glow*0.4
        let light = min(e[.highlights], 0)*0.7 - max(glow, 0)*0.25
        if shadow != 0 || light != 0 {
            i = spread("CIHighlightShadowAdjust", i, ["inputShadowAmount": min(max(shadow, -1), 1), "inputHighlightAmount": max(1 + light, 0.3), kCIInputRadiusKey: Double(long)*0.004])
        }
        if glow != 0 { i = curve(i, [0, 0.25 + 0.01*glow, 0.5 + 0.05*glow, 0.75 + 0.05*glow, 1]) }
        if e[.highlights] > 0 { i = curve(i, [0, 0.25, 0.5 + 0.03*e[.highlights], 0.75 + 0.12*e[.highlights], 1]) }
        if e[.brightness] != 0 { i = curve(i, [0, 0.25 + 0.11*e[.brightness], 0.5 + 0.15*e[.brightness], 0.75 + 0.11*e[.brightness], 1]) }
        if e[.contrast] != 0 { i = contrast(i, e[.contrast]) }
        let black = e[.blackPoint]
        if black > 0 { i = curve(i, [0, 0.25 - 0.13*black, 0.5 - 0.07*black, 0.75 - 0.02*black, 1], x: [0.12*black, 0.25, 0.5, 0.75, 1]) }
        if black < 0 { i = curve(i, [-0.14*black, 0.25 - 0.09*black, 0.5 - 0.04*black, 0.75, 1]) }
        if e[.vibrance] != 0 { i = filter("CIVibrance", i, ["inputAmount": e[.vibrance]]) }
        if e[.saturation] != 0 { i = saturation(i, 1 + e[.saturation]) }
        if e[.cast] != 0 { i = white(i, warm: e[.cast]*0.3, tint: e[.cast]*0.7) }
        if e.blackWhite {
            // Die Intensität verschiebt das Gewicht von Blau nach Rot, wie ein Farbfilter vor dem Objektiv.
            let r = 0.30 + 0.25*e[.bwIntensity], b = 0.11 - 0.10*e[.bwIntensity]
            let mix = CIVector(x: r, y: 1 - r - b, z: b, w: 0)
            i = filter("CIColorMatrix", i, ["inputRVector": mix, "inputGVector": mix, "inputBVector": mix])
            if e[.bwNeutrals] != 0 { i = curve(i, [0, 0.25 + 0.09*e[.bwNeutrals], 0.5 + 0.13*e[.bwNeutrals], 0.75 + 0.09*e[.bwNeutrals], 1]) }
            if e[.bwTone] != 0 { i = contrast(i, e[.bwTone]) }
        }
        i = apply(e.look, i)
        if e[.definition] > 0 { i = spread("CIUnsharpMask", i, [kCIInputRadiusKey: Double(long)*0.015, kCIInputIntensityKey: e[.definition]*0.35]) }
        if e[.sharpen] > 0 { i = spread("CISharpenLuminance", i, [kCIInputSharpnessKey: e[.sharpen]*1.6, kCIInputRadiusKey: max(1, Double(long)/2000)]) }
        return i.cropped(to: input.extent)
    }
    private static func apply(_ look: Look, _ image: CIImage) -> CIImage {
        func vivid(_ i: CIImage) -> CIImage { contrast(filter("CIVibrance", saturation(i, 1.12), ["inputAmount": 0.5]), 0.35) }
        func dramatic(_ i: CIImage) -> CIImage {
            contrast(saturation(filter("CIHighlightShadowAdjust", i, ["inputShadowAmount": 0.25, "inputHighlightAmount": 0.6]), 0.72), 0.7).cropped(to: image.extent)
        }
        switch look {
        case .none: return image
        case .vivid: return vivid(image)
        case .vividWarm: return white(vivid(image), warm: 0.28, tint: 0)
        case .vividCool: return white(vivid(image), warm: -0.28, tint: 0)
        case .dramatic: return dramatic(image)
        case .dramaticWarm: return white(dramatic(image), warm: 0.28, tint: 0)
        case .dramaticCool: return white(dramatic(image), warm: -0.28, tint: 0)
        case .mono: return filter("CIPhotoEffectMono", image, [:])
        case .silver: return filter("CIPhotoEffectTonal", image, [:])
        case .noir: return filter("CIPhotoEffectNoir", image, [:])
        }
    }

    /// Ecken des Bildes (oben links, oben rechts, unten rechts, unten links, von der Mitte aus gemessen) nach dem Kippen.
    /// Wie in der Fotos-App: Die Kamera dreht sich um den Winkel, Blickwinkel wie bei 28 mm Kleinbild, die Bildmitte bleibt stehen.
    static func tilted(_ w: Double, _ h: Double, pitch: Double, yaw: Double, turn: Double) -> [CGPoint] {
        let d = hypot(w, h) * 28/hypot(36, 24)
        func turned(_ x: Double, _ y: Double) -> CGPoint {
            let y1 = y*cos(pitch) - d*sin(pitch), z1 = y*sin(pitch) + d*cos(pitch)
            let x2 = x*cos(yaw) + z1*sin(yaw), z2 = z1*cos(yaw) - x*sin(yaw)
            return CGPoint(x: d*x2/z2, y: d*y1/z2)
        }
        let middle = turned(0, 0)
        return [(-w/2, h/2), (w/2, h/2), (w/2, -h/2), (-w/2, -h/2)].map { x, y in
            let p = turned(x, y), dx = p.x - middle.x, dy = p.y - middle.y
            return CGPoint(x: dx*cos(turn) - dy*sin(turn), y: dx*sin(turn) + dy*cos(turn))
        }
    }
    /// Nötige Vergrößerung, damit das gekippte Bild den ganzen Rahmen füllt.
    private static func fill(_ q: [CGPoint], _ w: Double, _ h: Double) -> Double {
        (0..<4).map { n -> Double in
            let a = q[n], b = q[(n + 1) % 4]
            let nx = a.y - b.y, ny = b.x - a.x
            return (abs(nx)*w/2 + abs(ny)*h/2) / abs(nx*a.x + ny*a.y)
        }.max() ?? 1
    }

    private static func angles(_ e: PhotoEdit) -> (turn: Double, pitch: Double, yaw: Double) { (-e[.straighten] * .pi/180, e[.vertical] * .pi/180, e[.horizontal] * .pi/180) }
    /// Wie stark das gekippte Foto vergrößert wird, damit es den Rahmen füllt.
    static func zoom(_ w: Double, _ h: Double, _ e: PhotoEdit) -> Double {
        let (turn, pitch, yaw) = angles(e)
        // Eine Spur größer, damit am Rand keine halb durchsichtigen Bildpunkte bleiben.
        if pitch != 0 || yaw != 0 { return fill(tilted(w, h, pitch: pitch, yaw: yaw, turn: turn), w, h) * (1 + 2/min(w, h)) }
        let c = abs(cos(turn)), s = abs(sin(turn))
        // So weit vergrößern, dass keine leeren Ecken entstehen.
        return max(c + s*h/w, c + s*w/h)
    }
    /// Umriss des ganzen gekippten Fotos in den Einheiten von `PhotoEdit.crop`, ab oben links im Uhrzeigersinn.
    static func outline(_ w: Double, _ h: Double, _ e: PhotoEdit) -> [CGPoint] {
        let (turn, pitch, yaw) = angles(e)
        guard turn != 0 || pitch != 0 || yaw != 0 else { return CropMath.unit }
        let k = zoom(w, h, e)
        return CropMath.clipped(tilted(w, h, pitch: pitch, yaw: yaw, turn: turn).map { CGPoint(x: 0.5 + $0.x*k/w, y: 0.5 - $0.y*k/h) }, to: CGRect(x: -0.75, y: -0.75, width: 2.5, height: 2.5))
    }
    private static func oriented(_ input: CIImage, _ e: PhotoEdit) -> CIImage {
        var i = atOrigin(input)
        switch e.quarter % 4 {
        case 1: i = i.transformed(by: CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 0, ty: 0))
        case 2: i = i.transformed(by: CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: 0, ty: 0))
        case 3: i = i.transformed(by: CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: 0))
        default: break
        }
        if e.flipped { i = i.transformed(by: CGAffineTransform(scaleX: -1, y: 1)) }
        return atOrigin(i)
    }
    private static func warped(_ i: CIImage, _ w: Double, _ h: Double, _ e: PhotoEdit, extra: Double = 1) -> CIImage {
        let (turn, pitch, yaw) = angles(e), k = zoom(w, h, e)*extra
        if pitch != 0 || yaw != 0 {
            let q = tilted(w, h, pitch: pitch, yaw: yaw, turn: turn)
            func corner(_ n: Int) -> CIVector { CIVector(x: w/2 + q[n].x*k, y: h/2 + q[n].y*k) }
            return filter("CIPerspectiveTransform", i, ["inputTopLeft": corner(0), "inputTopRight": corner(1), "inputBottomRight": corner(2), "inputBottomLeft": corner(3)])
        }
        guard turn != 0 else { return i }
        return i.transformed(by: CGAffineTransform(translationX: w/2, y: h/2).rotated(by: turn).scaledBy(x: k, y: k).translatedBy(x: -w/2, y: -h/2))
    }
    static func geometry(_ input: CIImage, _ e: PhotoEdit) -> CIImage {
        var i = oriented(input, e)
        let frame = i.extent, w = frame.width, h = frame.height
        let (turn, pitch, yaw) = angles(e), tilt = pitch != 0 || yaw != 0
        var area = frame
        if e.crop != PhotoEdit.full {
            let c = CGRect(x: e.crop.minX*w, y: (1 - e.crop.maxY)*h, width: e.crop.width*w, height: e.crop.height*h)
            let x = c.minX.rounded(), y = c.minY.rounded()
            area = CGRect(x: x, y: y, width: max(1, c.maxX.rounded() - x), height: max(1, c.maxY.rounded() - y))
            if !tilt, turn == 0 { area = area.intersection(frame) }
        }
        if tilt {
            let photo = warped(i, w, h, e)
            // Reicht der Ausschnitt bis an die Kante des Fotos, füllt eine etwas größere Fassung die halb durchsichtigen Randpunkte.
            i = frame.insetBy(dx: -0.5, dy: -0.5).contains(area) ? photo : photo.composited(over: warped(i, w, h, e, extra: 1 + 6/min(w, h)))
        } else if turn != 0 { i = warped(i.clampedToExtent(), w, h, e) }
        return atOrigin(i.cropped(to: area))
    }
    /// Das ganze gekippte Foto zum Zuschneiden, außerhalb durchsichtig. Dazu der gezeigte Bereich in den Einheiten von `PhotoEdit.crop`.
    static func canvas(_ image: CGImage, _ edit: PhotoEdit, pixels: Double = 2600) -> (CGImage, CGRect)? {
        var e = edit; e.crop = PhotoEdit.full
        let i = oriented(tones(CIImage(cgImage: image), e), e), w = i.extent.width, h = i.extent.height
        let points = outline(w, h, e)
        guard points != CropMath.unit else { return render(image, e).map { ($0, PhotoEdit.full) } }
        let shown = CropMath.bounds(points)
        let area = CGRect(x: shown.minX*w, y: (1 - shown.maxY)*h, width: shown.width*w, height: shown.height*h)
        let scale = min(1, pixels/max(area.width, area.height))
        let small = warped(i, w, h, e).cropped(to: area).transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let space = image.colorSpace.flatMap { $0.model == .rgb && $0.supportsOutput ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        return context.createCGImage(small, from: CGRect(x: area.minX*scale, y: area.minY*scale, width: area.width*scale, height: area.height*scale), format: .RGBA8, colorSpace: space).map { ($0, shown) }
    }
    /// Vignette und Korn beziehen sich auf den fertigen Ausschnitt.
    static func finish(_ input: CIImage, _ e: PhotoEdit) -> CIImage {
        var i = input
        let f = i.extent, long = max(f.width, f.height)
        if e[.vignette] != 0 {
            i = filter("CIVignetteEffect", i, [kCIInputCenterKey: CIVector(x: f.midX, y: f.midY), kCIInputRadiusKey: Double(long)*(0.25 + 0.5*e[.vignetteRadius]),
                                              kCIInputIntensityKey: e[.vignette], "inputFalloff": 0.1 + 0.8*e[.vignetteSoftness]]).cropped(to: f)
        }
        if e.blackWhite, e[.bwGrain] > 0, let noise = CIFilter(name: "CIRandomGenerator")?.outputImage {
            let size = max(1, long/1600), a = e[.bwGrain]*0.22
            // Der Deckkraft-Kanal ist gleichmäßig zufällig; die Farben sind mit ihm verrechnet und wären zu grell.
            let gray = CIVector(x: 0, y: 0, z: 0, w: a)
            let grain = filter("CIColorMatrix", noise.transformed(by: CGAffineTransform(scaleX: size, y: size)),
                               ["inputRVector": gray, "inputGVector": gray, "inputBVector": gray, "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputBiasVector": CIVector(x: 0.5 - a/2, y: 0.5 - a/2, z: 0.5 - a/2, w: 1)]).cropped(to: f)
            i = filter("CISoftLightBlendMode", grain, [kCIInputBackgroundImageKey: i]).cropped(to: f)
        }
        return i
    }
    static func render(_ image: CGImage, _ edit: PhotoEdit) -> CGImage? {
        guard !edit.isNeutral else { return image }
        let result = finish(geometry(tones(CIImage(cgImage: image), edit), edit), edit)
        let space = image.colorSpace.flatMap { $0.model == .rgb && $0.supportsOutput ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        return context.createCGImage(result, from: result.extent, format: .RGBA8, colorSpace: space)
    }
}

/// Dateiendung der exportierten Fassung. Formate wie RAW lassen sich nicht schreiben und werden zu JPEG.
func editedType(_ url: URL) -> (type: UTType, name: String) {
    let kind = UTType(filenameExtension: url.pathExtension) ?? .jpeg
    if let same = [UTType.jpeg, .heic, .png, .tiff].first(where: { kind == $0 }) { return (same, url.lastPathComponent) }
    return (.jpeg, url.deletingPathExtension().lastPathComponent + ".jpg")
}
func writeEdited(_ url: URL, _ edit: PhotoEdit, label: String? = nil, to target: URL) throws {
    func fail() -> Error { ReviewError("„\(url.lastPathComponent)“ konnte nicht bearbeitet gespeichert werden.") }
    guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
          var info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
          let w = info[kCGImagePropertyPixelWidth] as? Int, let h = info[kCGImagePropertyPixelHeight] as? Int,
          let image = preview(url, pixels: max(w, h)), let edited = Darkroom.render(image, edit),
          let result = label.map({ labeled(edited, $0) }) ?? edited,
          let output = CGImageDestinationCreateWithURL(target as CFURL, editedType(url).type.identifier as CFString, 1, nil) else { throw fail() }
    // Aufnahmedatum, Kamera und Ort bleiben erhalten; gedreht ist das Bild jetzt schon selbst.
    info[kCGImagePropertyOrientation] = 1
    if var tiff = info[kCGImagePropertyTIFFDictionary] as? [CFString: Any] { tiff[kCGImagePropertyTIFFOrientation] = 1; info[kCGImagePropertyTIFFDictionary] = tiff }
    if var exif = info[kCGImagePropertyExifDictionary] as? [CFString: Any] {
        exif[kCGImagePropertyExifPixelXDimension] = result.width; exif[kCGImagePropertyExifPixelYDimension] = result.height
        info[kCGImagePropertyExifDictionary] = exif
    }
    for key in [kCGImagePropertyPixelWidth, kCGImagePropertyPixelHeight, kCGImagePropertyDepth, kCGImagePropertyProfileName, kCGImagePropertyColorModel] { info[key] = nil }
    info[kCGImageDestinationLossyCompressionQuality] = 0.92
    CGImageDestinationAddImage(output, result, info as CFDictionary)
    guard CGImageDestinationFinalize(output) else { throw fail() }
}

// MARK: Speichern

/// Merkt sich die Bearbeitungen je Bildordner in einer eigenen Datei der App.
@MainActor final class EditStore: ObservableObject {
    static let shared = EditStore()
    @Published private var folders = [String: [String: PhotoEdit]]()
    /// Zuletzt kopierte Änderungen, zum Einsetzen in andere Bilder.
    @Published var clipboard: PhotoEdit?
    /// Was das Einsetzen ersetzt hat, je Schritt. Gilt bis zum Beenden der App.
    @Published private(set) var pastes = [Paste]()
    struct Paste { let folder: String, photos: [URL: (before: PhotoEdit, after: PhotoEdit)] }
    private let root: URL

    init(root: URL? = nil) {
        self.root = root ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "io.github.stefcollabcode.bildauswahl").appendingPathComponent("Bearbeitungen")
    }
    private func file(_ folder: URL) -> URL { root.appendingPathComponent(Library.folderKey(folder) + ".json") }
    /// Beim Öffnen eines Ordners laden, bevor seine Bilder erscheinen.
    func load(_ folder: URL) throws {
        let file = file(folder)
        guard FileManager.default.fileExists(atPath: file.path) else { folders[folder.standardizedFileURL.path] = [:]; return }
        folders[folder.standardizedFileURL.path] = try JSONDecoder().decode([String: PhotoEdit].self, from: Data(contentsOf: file))
    }
    /// Übernimmt die Bearbeitungen für einen umbenannten Ordner. Die alten bleiben bis `forget` liegen.
    func copy(_ old: URL, to new: URL) throws {
        let from = file(old), to = file(new)
        folders[new.standardizedFileURL.path] = nil
        guard FileManager.default.fileExists(atPath: from.path) else { try? FileManager.default.removeItem(at: to); return }
        try Data(contentsOf: from).write(to: to, options: .atomic)
    }
    /// Beim nächsten Zugriff auf den neuen Pfad wird frisch geladen.
    func forget(_ old: URL) {
        try? FileManager.default.removeItem(at: file(old)); folders[old.standardizedFileURL.path] = nil
    }
    /// Für Bücher mit Bildern aus Ordnern, die gerade nicht geöffnet sind.
    func prepare(_ folder: URL) throws { if folders[folder.standardizedFileURL.path] == nil { try load(folder) } }
    subscript(_ url: URL) -> PhotoEdit { folders[url.deletingLastPathComponent().standardizedFileURL.path]?[url.lastPathComponent] ?? PhotoEdit() }
    func isEdited(_ url: URL) -> Bool { !self[url].isNeutral }

    /// Was das Einsetzen der kopierten Änderungen an diesen Fotos ändern würde.
    func pasting(_ photos: [URL]) -> [URL: PhotoEdit] {
        guard let clipboard else { return [:] }
        return Dictionary(uniqueKeysWithValues: Set(photos).map { ($0, self[$0].pasting(clipboard)) }).filter { self[$0.key] != $0.value }
    }
    /// Wie viele davon schon eigenes Licht oder eigene Farben haben, die dabei verloren gingen.
    func replaced(_ changes: [URL: PhotoEdit]) -> Int { changes.keys.filter { self[$0].pasting(PhotoEdit()) != self[$0] }.count }
    /// Setzt ein und merkt sich den alten Stand aller Fotos als einen Schritt. Liefert, wie viele Fotos sich geändert haben.
    @discardableResult func paste(into photos: [URL], folder: URL) throws -> Int {
        let changes = pasting(photos)
        guard !changes.isEmpty else { return 0 }
        let step = Paste(folder: folder.standardizedFileURL.path, photos: Dictionary(uniqueKeysWithValues: changes.map { ($0.key, (self[$0.key], $0.value)) }))
        try set(changes)
        pastes.append(step); if pastes.count > 20 { pastes.removeFirst() }
        return changes.count
    }
    /// Der letzte Schritt in diesem Ordner.
    func lastPaste(_ folder: URL?) -> Paste? { folder.flatMap { f in pastes.last { $0.folder == f.standardizedFileURL.path } } }
    /// Nimmt den letzten Schritt zurück. Was seitdem einzeln geändert wurde, bleibt.
    @discardableResult func undoPaste(_ folder: URL) throws -> Int {
        guard let i = pastes.lastIndex(where: { $0.folder == folder.standardizedFileURL.path }) else { return 0 }
        let back = pastes[i].photos.filter { self[$0.key] == $0.value.after }.mapValues(\.before)
        try set(back); pastes.remove(at: i)
        return back.count
    }

    func set(_ changes: [URL: PhotoEdit]) throws {
        for (folder, group) in Dictionary(grouping: changes, by: { $0.key.deletingLastPathComponent() }) {
            let path = folder.standardizedFileURL.path
            if folders[path] == nil { try load(folder) }
            var next = folders[path] ?? [:]
            for (url, edit) in group { next[url.lastPathComponent] = edit.isNeutral ? nil : edit }
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try JSONEncoder().encode(next).write(to: file(folder), options: .atomic)
            folders[path] = next
        }
    }
}
