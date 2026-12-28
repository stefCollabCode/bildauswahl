import SwiftUI

// Bearbeiten-Ansicht. Aufbau, Reihenfolge und Namen folgen der Fotos-App.

enum EditTab: String, CaseIterable, Identifiable {
    case adjust = "Anpassen", filters = "Filter", crop = "Zuschneiden"
    var id: Self { self }
}

enum CropRatio: String, CaseIterable, Identifiable {
    case original = "Original", free = "Freiform", square = "Quadratisch"
    case r16x9 = "16:9", r10x8 = "10:8", r7x5 = "7:5", r4x3 = "4:3", r5x3 = "5:3", r3x2 = "3:2"
    var id: Self { self }
    /// Breite geteilt durch Höhe im Querformat; nil heißt frei oder wie das Original.
    var value: Double? {
        switch self {
        case .original, .free: return nil
        case .square: return 1
        default:
            let parts = rawValue.split(separator: ":").compactMap { Double($0) }
            return parts[0]/parts[1]
        }
    }
}

/// Rechnet in den Einheiten von `PhotoEdit.crop`. Der Ausschnitt bleibt immer innerhalb des Umrisses `outline`,
/// also dort, wo wirklich Foto ist.
enum CropMath {
    static let smallest = 0.05
    static let unit = [CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 0), CGPoint(x: 1, y: 1), CGPoint(x: 0, y: 1)]
    static func bounds(_ outline: [CGPoint]) -> CGRect {
        let x = outline.map(\.x), y = outline.map(\.y)
        return CGRect(x: x.min()!, y: y.min()!, width: x.max()! - x.min()!, height: y.max()! - y.min()!)
    }
    /// Schneidet einen Umriss am Rechteck ab. Bei starkem Kippen wäre das Foto sonst riesig und der Rahmen darin winzig.
    static func clipped(_ outline: [CGPoint], to r: CGRect) -> [CGPoint] {
        let sides: [(CGPoint) -> Double] = [{ $0.x - r.minX }, { r.maxX - $0.x }, { $0.y - r.minY }, { r.maxY - $0.y }]
        return sides.reduce(outline) { points, side in
            points.indices.flatMap { n -> [CGPoint] in
                let a = points[n], b = points[(n + 1) % points.count], da = side(a), db = side(b)
                let cut = CGPoint(x: a.x + (b.x - a.x)*da/(da - db), y: a.y + (b.y - a.y)*da/(da - db))
                if da >= 0 { return db >= 0 ? [a] : [a, cut] }
                return db >= 0 ? [cut] : []
            }
        }
    }
    static func inside(_ r: CGRect, _ outline: [CGPoint]) -> Bool {
        [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)].allSatisfy { p in
            outline.indices.allSatisfy { n in
                let a = outline[n], b = outline[(n + 1) % outline.count]
                return (b.x - a.x)*(p.y - a.y) - (b.y - a.y)*(p.x - a.x) >= -1e-6*hypot(b.x - a.x, b.y - a.y)
            }
        }
    }
    private static func mix(_ a: CGRect, _ b: CGRect, _ t: Double) -> CGRect {
        CGRect(x: a.minX + (b.minX - a.minX)*t, y: a.minY + (b.minY - a.minY)*t, width: a.width + (b.width - a.width)*t, height: a.height + (b.height - a.height)*t)
    }
    /// So weit wie möglich von `good` nach `wish`. Der Umriss hat keine Dellen, deshalb genügt Halbieren.
    static func reach(_ good: CGRect, _ wish: CGRect, _ outline: [CGPoint]) -> CGRect {
        if inside(wish, outline) { return wish }
        var low = 0.0, high = 1.0
        for _ in 0..<40 { let t = (low + high)/2; if inside(mix(good, wish, t), outline) { low = t } else { high = t } }
        return mix(good, wish, low)
    }
    /// Rutscht an schrägen Kanten entlang, statt hängen zu bleiben.
    static func moved(_ r: CGRect, dx: Double, dy: Double, outline: [CGPoint] = unit) -> CGRect {
        let across = reach(r, r.offsetBy(dx: dx, dy: 0), outline), first = reach(across, across.offsetBy(dx: 0, dy: dy), outline)
        let down = reach(r, r.offsetBy(dx: 0, dy: dy), outline), second = reach(down, down.offsetBy(dx: dx, dy: 0), outline)
        func rest(_ a: CGRect) -> Double { hypot(a.minX - r.minX - dx, a.minY - r.minY - dy) }
        return rest(first) <= rest(second) ? first : second
    }
    /// `sx`, `sy`: welche Kante gezogen wird (-1 links/oben, 1 rechts/unten, 0 keine). `ratio` ist Breite/Höhe in Anteilen.
    static func resized(_ r: CGRect, sx: Int, sy: Int, dx: Double, dy: Double, ratio: Double?, outline: [CGPoint] = unit) -> CGRect {
        guard let ratio else {
            var x0 = r.minX, x1 = r.maxX
            if sx < 0 { x0 = min(x0 + dx, x1 - smallest) }
            if sx > 0 { x1 = max(x1 + dx, x0 + smallest) }
            let wide = reach(r, CGRect(x: x0, y: r.minY, width: x1 - x0, height: r.height), outline)
            var y0 = r.minY, y1 = r.maxY
            if sy < 0 { y0 = min(y0 + dy, y1 - smallest) }
            if sy > 0 { y1 = max(y1 + dy, y0 + smallest) }
            return reach(wide, CGRect(x: wide.minX, y: y0, width: wide.width, height: y1 - y0), outline)
        }
        // Mit festem Verhältnis bleibt die gegenüberliegende Ecke stehen.
        let wish = sx != 0 ? r.width + Double(sx)*dx : (r.height + Double(sy)*dy)*ratio
        let w = max(wish, min(r.width, max(smallest, smallest*ratio))), h = w/ratio
        return reach(r, CGRect(x: sx < 0 ? r.maxX - w : r.minX, y: sy < 0 ? r.maxY - h : r.minY, width: w, height: h), outline)
    }
    /// Größter Ausschnitt mit diesem Verhältnis, möglichst um dieselbe Mitte.
    static func fitted(_ r: CGRect, ratio: Double, outline: [CGPoint] = unit) -> CGRect {
        guard outline != unit else {
            let w = min(1, ratio), h = w/ratio
            return CGRect(x: min(max(r.midX - w/2, 0), 1 - w), y: min(max(r.midY - h/2, 0), 1 - h), width: w, height: h)
        }
        return reach(CGRect(x: r.midX, y: r.midY, width: 0, height: 0), CGRect(x: r.midX - 5*ratio, y: r.midY - 5, width: 10*ratio, height: 10), outline)
    }
    /// Holt einen Ausschnitt, der nach dem Kippen über das Foto hinausragt, wieder hinein. Die Form bleibt gleich.
    static func rescued(_ r: CGRect, _ outline: [CGPoint]) -> CGRect {
        if inside(r, outline) { return r }
        let scale = min(1/r.width, 1/r.height, 1), w = r.width*scale, h = r.height*scale
        return reach(CGRect(x: 0.5 - w/2, y: 0.5 - h/2, width: w, height: h), r, outline)
    }
}

@MainActor final class EditSession: ObservableObject {
    @Published private(set) var url: URL?
    @Published var edit = PhotoEdit() { didSet { if edit != oldValue { refresh() } } }
    @Published var tab = EditTab.adjust { didSet { if tab != oldValue { zoom = 1; refresh() } } }
    @Published var showOriginal = false { didSet { refresh() } }
    @Published var zoom = 1.0
    @Published var ratio = CropRatio.free
    @Published var portrait = false
    @Published private(set) var image: CGImage?
    /// Welchen Bereich `image` zeigt. Beim Zuschneiden ist das ganze gekippte Foto zu sehen.
    @Published private(set) var shown = PhotoEdit.full
    @Published private(set) var looks = [Look: CGImage]()
    @Published private(set) var failed = false
    @Published var asking = false
    @Published private(set) var waving = false
    private(set) var saved = PhotoEdit()
    private var base: CGImage?
    private var rendering = false
    private var stale = false
    private var last: (PhotoEdit, Bool)?
    /// Ausschnitt und Winkel, bevor an den Reglern gedreht wurde, und was daraus zuletzt entstand.
    private var anchor: PhotoEdit?, produced: PhotoEdit?

    var active: Bool { url != nil }
    var changed: Bool { edit != saved }

    func start(_ next: URL) {
        close()
        saved = EditStore.shared[next]; edit = saved
        tab = .adjust; ratio = .free; url = next
        Task {
            let loaded = await Loading.run(next, big: true) { preview(next, pixels: 2600) }
            guard url == next else { return }
            base = loaded; failed = loaded == nil; portrait = loaded.map { $0.height > $0.width } ?? false
            if edit.quarter % 2 != 0 { portrait.toggle() }
            refresh()
            guard let loaded else { return }
            let samples = await Task.detached(priority: .utility) { () -> [Look: CGImage] in
                let small = Darkroom.reduced(loaded, to: 260)
                return Dictionary(uniqueKeysWithValues: Look.allCases.compactMap { look in
                    var e = PhotoEdit(); e.look = look
                    return Darkroom.render(small, e).map { (look, $0) }
                })
            }.value
            if url == next { looks = samples }
        }
    }
    func close() {
        url = nil; base = nil; image = nil; shown = PhotoEdit.full; last = nil; anchor = nil; produced = nil; looks = [:]; failed = false; showOriginal = false; asking = false; zoom = 1
    }
    /// Immer nur eine Berechnung gleichzeitig; danach gilt der neueste Stand der Regler.
    private func refresh() {
        guard let base, let current = url else { return }
        guard !rendering else { stale = true; return }
        rendering = true; stale = false
        var wanted = showOriginal ? PhotoEdit() : edit
        let whole = tab == .crop && !showOriginal
        if whole { wanted.crop = PhotoEdit.full }
        if let last, last == (wanted, whole) { rendering = false; return }
        last = (wanted, whole)
        let job = wanted
        Task {
            let result = await Task.detached(priority: .userInitiated) { whole ? Darkroom.canvas(base, job) : Darkroom.render(base, job).map { ($0, PhotoEdit.full) } }.value
            rendering = false
            if url == current, let result { image = result.0; shown = result.1 }
            if stale || url != current { refresh() }
        }
    }

    // Ausschnitt
    /// Seitenverhältnis des ganzen, schon gedrehten Bildes.
    var frameRatio: Double {
        guard let base else { return 1 }
        let r = Double(base.width)/Double(base.height)
        return edit.quarter % 2 == 0 ? r : 1/r
    }
    /// Umriss des gekippten Fotos, innerhalb dessen der Ausschnitt liegen darf.
    var outline: [CGPoint] { outline(edit) }
    private func outline(_ e: PhotoEdit) -> [CGPoint] { size(e).map { Darkroom.outline($0.width, $0.height, e) } ?? CropMath.unit }
    private func size(_ e: PhotoEdit) -> CGSize? { base.map { e.quarter % 2 == 0 ? CGSize(width: $0.width, height: $0.height) : CGSize(width: $0.height, height: $0.width) } }
    /// Verstellt einen Regler. Beim Kippen bleibt der gewählte Ausschnitt an seiner Stelle im Foto, soweit er dort noch Platz hat.
    /// Gerechnet wird immer vom Stand vor dem Drehen aus, damit beim Zurückdrehen nichts verloren geht.
    func set(_ knob: Knob, _ value: Double) {
        guard [.straighten, .vertical, .horizontal].contains(knob) else { edit[knob] = value; return }
        var next = edit; next[knob] = value
        func same(_ a: PhotoEdit) -> Bool { a.crop == edit.crop && a.quarter == edit.quarter && a.flipped == edit.flipped && [.straighten, .vertical, .horizontal].allSatisfy { a[$0] == edit[$0] } }
        if produced.map(same) != true { anchor = edit }
        if let anchor, let size = size(edit) {
            if anchor.crop == PhotoEdit.full { next.crop = PhotoEdit.full } else {
                let k = Darkroom.zoom(size.width, size.height, next)/Darkroom.zoom(size.width, size.height, anchor), c = anchor.crop
                let moved = CGRect(x: 0.5 + (c.minX - 0.5)*k, y: 0.5 + (c.minY - 0.5)*k, width: c.width*k, height: c.height*k)
                next.crop = [.straighten, .vertical, .horizontal].allSatisfy { next[$0] == anchor[$0] } ? c : CropMath.rescued(moved, outline(next))
            }
        }
        produced = next; edit = next
    }
    /// Verhältnis in Anteilen, wie `CropMath` es braucht.
    var unitRatio: Double? {
        if ratio == .original { return 1 }
        return ratio.value.map { (portrait ? 1/$0 : $0)/frameRatio }
    }
    func choose(_ next: CropRatio) {
        ratio = next
        fit()
    }
    func turnFrame() { portrait.toggle(); fit() }
    private func fit() { if let unitRatio { edit.crop = CropMath.fitted(edit.crop, ratio: unitRatio, outline: outline) } }
    func resetFrame() {
        if edit.quarter % 2 != 0 { portrait.toggle() }
        ratio = .free; edit = PhotoEdit().pasting(edit)
    }
    /// Zauberstab: stellt die Regler ein, beim zweiten Mal stehen sie wieder wie davor.
    func wave() {
        if edit.wandOn { edit.unwave(); return }
        guard let base, let current = url, !waving else { return }
        waving = true
        Task {
            let found = await Task.detached(priority: .userInitiated) { Darkroom.automatic(base) }.value
            waving = false
            if url == current { edit.wave(found) }
        }
    }
    func rotate() {
        portrait.toggle()
        var next = edit; next.rotateLeft()
        if next.crop != PhotoEdit.full { next.crop = CropMath.rescued(next.crop, outline(next)) }
        edit = next
    }
}

extension Darkroom {
    static func reduced(_ image: CGImage, to pixels: CGFloat) -> CGImage {
        let i = CIImage(cgImage: image), scale = min(1, pixels/max(i.extent.width, i.extent.height))
        let small = i.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        return context.createCGImage(small, from: small.extent.integral) ?? image
    }
}

// MARK: Ansicht

struct EditorView: View {
    @ObservedObject var session: EditSession

    var body: some View {
        HStack(spacing: 0) {
            canvas.frame(maxWidth: .infinity, maxHeight: .infinity).background(Color(nsColor: .underPageBackgroundColor))
            Divider()
            ScrollView {
                Group {
                    switch session.tab {
                    case .adjust: AdjustPanel(session: session)
                    case .filters: FilterPanel(session: session)
                    case .crop: CropPanel(session: session)
                    }
                }.padding(14)
            }.frame(width: 270).background(.bar)
        }
    }
    private var canvas: some View {
        GeometryReader { geo in
            if let image = session.image {
                let cropping = session.tab == .crop && !session.showOriginal
                let room = CGSize(width: max(geo.size.width - 48, 40), height: max(geo.size.height - 48, 40))
                let scale = min(room.width/CGFloat(image.width), room.height/CGFloat(image.height))
                let size = CGSize(width: CGFloat(image.width)*scale, height: CGFloat(image.height)*scale)
                if cropping {
                    Image(decorative: image, scale: 1).resizable().frame(width: size.width, height: size.height)
                        .overlay { CropFrame(crop: $session.edit.crop, ratio: session.unitRatio, size: size, shown: session.shown, outline: session.outline) }
                        .frame(width: geo.size.width, height: geo.size.height)
                } else {
                    ScrollView([.horizontal, .vertical], showsIndicators: session.zoom > 1) {
                        Image(decorative: image, scale: 1).resizable()
                            .frame(width: size.width*session.zoom, height: size.height*session.zoom)
                            .frame(minWidth: geo.size.width, minHeight: geo.size.height)
                    }.scrollDisabled(session.zoom == 1)
                }
            } else if session.failed {
                ContentUnavailableView("Dieses Foto lässt sich nicht bearbeiten", systemImage: "photo.badge.exclamationmark")
            } else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
        }.overlay(alignment: .top) {
            if session.showOriginal { Text("Original").font(.callout.weight(.semibold)).padding(.horizontal, 12).padding(.vertical, 5).background(.regularMaterial, in: Capsule()).padding(12) }
        }
    }
}

/// Regler wie in der Fotos-App: Name links, Wert rechts, Doppelklick setzt zurück.
private struct KnobRow: View {
    @ObservedObject var session: EditSession
    let knob: Knob
    var body: some View {
        let value = session.edit[knob]
        VStack(spacing: 2) {
            HStack {
                Text(knob.title)
                Spacer()
                Text(abs(knob.range.upperBound) > 1 ? String(format: "%.1f°", locale: .current, value) : String(format: "%.2f", locale: .current, value))
                    .monospacedDigit().foregroundStyle(.secondary)
            }.contentShape(Rectangle()).onTapGesture(count: 2) { session.set(knob, knob.standard) }
                .help("Doppelklick setzt den Regler zurück")
            Slider(value: Binding(get: { session.edit[knob] }, set: { session.set(knob, $0) }), in: knob.range).labelsHidden()
                .accessibilityLabel(knob.title)
        }.font(.callout).controlSize(.small)
    }
}

/// Knopf, der nur wirkt, solange er gedrückt ist.
struct HoldStyle: ButtonStyle {
    let changed: (Bool) -> Void
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.padding(.horizontal, 6).padding(.vertical, 4).contentShape(Rectangle())
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(configuration.isPressed ? 0.15 : 0)))
            .onChange(of: configuration.isPressed) { _, down in changed(down) }
    }
}

private struct AdjustPanel: View {
    @ObservedObject var session: EditSession
    @AppStorage("editSections") private var open = "Hell,Farbe"

    private struct Part { let title: String, icon: String, knobs: [Knob] }
    private let parts = [
        Part(title: "Hell", icon: "sun.max", knobs: [.brilliance, .exposure, .highlights, .shadows, .brightness, .contrast, .blackPoint]),
        Part(title: "Farbe", icon: "circle.hexagongrid", knobs: [.saturation, .vibrance, .cast]),
        Part(title: "Schwarzweiß", icon: "circle.lefthalf.filled", knobs: [.bwIntensity, .bwNeutrals, .bwTone, .bwGrain]),
        Part(title: "Weißabgleich", icon: "thermometer.medium", knobs: [.temperature, .tint]),
        Part(title: "Auflösung", icon: "triangle.lefthalf.filled", knobs: [.definition]),
        Part(title: "Störungen reduzieren", icon: "circle.dotted", knobs: [.noise]),
        Part(title: "Schärfen", icon: "triangle", knobs: [.sharpen]),
        Part(title: "Vignette", icon: "smallcircle.filled.circle", knobs: [.vignette, .vignetteRadius, .vignetteSoftness]),
    ]
    private func isOpen(_ title: String) -> Binding<Bool> {
        Binding(get: { open.split(separator: ",").contains { $0 == title } }, set: { on in
            var all = open.split(separator: ",").map(String.init).filter { $0 != title }
            if on { all.append(title) }
            open = all.joined(separator: ",")
        })
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(parts, id: \.title) { part in
                let mono = part.title == "Schwarzweiß"
                let used = part.knobs.contains { session.edit[$0] != $0.standard } || (mono && session.edit.blackWhite)
                DisclosureGroup(isExpanded: isOpen(part.title)) {
                    VStack(spacing: 8) {
                        if mono { Toggle("Schwarzweiß", isOn: $session.edit.blackWhite).toggleStyle(.switch).controlSize(.small).frame(maxWidth: .infinity, alignment: .leading) }
                        ForEach(part.knobs, id: \.self) { KnobRow(session: session, knob: $0) }.disabled(mono && !session.edit.blackWhite)
                    // Ohne seitlichen Rand schneidet die aufklappbare Gruppe manche Namen ab.
                    }.padding(.vertical, 6).padding(.horizontal, 4)
                } label: {
                    HStack {
                        Image(systemName: part.icon).frame(width: 20)
                        Text(part.title).font(.headline)
                        Spacer()
                        if used {
                            Button { reset(part) } label: { Image(systemName: "arrow.uturn.backward") }.buttonStyle(.plain)
                                .help("„\(part.title)“ zurücksetzen").accessibilityLabel("\(part.title) zurücksetzen")
                        }
                    }
                }
                Divider()
            }
            Button("Anpassungen zurücksetzen") {
                var next = PhotoEdit().pasting(PhotoEdit())
                next.look = session.edit.look
                session.edit = session.edit.pasting(next)
            }.frame(maxWidth: .infinity).disabled(!parts.contains { $0.knobs.contains { session.edit[$0] != $0.standard } } && !session.edit.wandOn && !session.edit.blackWhite)
        }
        // Nach dem Zauberstab aufklappen, was er verstellt hat.
        .onChange(of: session.edit.wandOn) { _, on in
            guard on else { return }
            for part in parts where part.knobs.contains(where: { PhotoEdit.wand.contains($0) && session.edit[$0] != 0 }) { isOpen(part.title).wrappedValue = true }
        }
    }
    private func reset(_ part: Part) {
        var next = session.edit
        for knob in part.knobs { next[knob] = knob.standard }
        if part.title == "Schwarzweiß" { next.blackWhite = false }
        session.edit = next
    }
}

private struct FilterPanel: View {
    @ObservedObject var session: EditSession
    var body: some View {
        VStack(spacing: 12) {
            ForEach(Look.allCases, id: \.self) { look in
                let on = session.edit.look == look
                Button { session.edit.look = look } label: {
                    VStack(spacing: 5) {
                        Color.primary.opacity(0.06).frame(height: 120)
                            .overlay { if let sample = session.looks[look] { Image(decorative: sample, scale: 1).resizable().scaledToFill() } }
                            .clipShape(RoundedRectangle(cornerRadius: 7)).padding(3)
                            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(on ? Color.accentColor : .clear, lineWidth: 3) }
                        Text(look.title).font(.callout.weight(on ? .semibold : .regular))
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}

private struct CropPanel: View {
    @ObservedObject var session: EditSession
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach([Knob.straighten, .vertical, .horizontal], id: \.self) { KnobRow(session: session, knob: $0) }
            Text("Vom Foto geht nichts verloren. Ziehe den Rahmen jederzeit wieder größer oder an eine andere Stelle.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Divider()
            Button { session.edit.flip() } label: { Label("Spiegeln", systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right").frame(maxWidth: .infinity) }
            Divider()
            HStack {
                Text("Verhältnis").font(.headline)
                Spacer()
                Button { session.turnFrame() } label: { Image(systemName: session.portrait ? "rectangle.portrait" : "rectangle") }
                    .help("Zwischen Hoch- und Querformat wechseln").accessibilityLabel("Hoch- oder Querformat")
                    .disabled(session.ratio.value == nil || session.ratio == .square)
            }
            Picker("Verhältnis", selection: Binding(get: { session.ratio }, set: { session.choose($0) })) {
                ForEach(CropRatio.allCases) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.radioGroup).labelsHidden()
            Divider()
            Button("Zurücksetzen") { session.resetFrame() }
                .frame(maxWidth: .infinity).disabled(session.edit == PhotoEdit().pasting(session.edit))
        }
    }
}

private struct CropFrame: View {
    @Binding var crop: CGRect
    let ratio: Double?
    let size: CGSize
    /// Bereich, den die gezeichnete Fläche abdeckt, und der Umriss des Fotos darin.
    let shown: CGRect, outline: [CGPoint]
    @State private var start: CGRect?
    private func point(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: (x - shown.minX)/shown.width*size.width, y: (y - shown.minY)/shown.height*size.height) }

    var body: some View {
        let a = point(crop.minX, crop.minY), b = point(crop.maxX, crop.maxY), r = CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y)
        ZStack(alignment: .topLeading) {
            Path { p in p.addLines(outline.map { point($0.x, $0.y) }); p.closeSubpath(); p.addRect(r) }
                .fill(.black.opacity(0.55), style: FillStyle(eoFill: true)).allowsHitTesting(false)
            Path { p in
                for t in [1.0/3, 2.0/3] {
                    p.move(to: CGPoint(x: r.minX + r.width*t, y: r.minY)); p.addLine(to: CGPoint(x: r.minX + r.width*t, y: r.maxY))
                    p.move(to: CGPoint(x: r.minX, y: r.minY + r.height*t)); p.addLine(to: CGPoint(x: r.maxX, y: r.minY + r.height*t))
                }
            }.stroke(.white.opacity(0.5), lineWidth: 0.7).allowsHitTesting(false)
            Rectangle().strokeBorder(.white, lineWidth: 1.5).contentShape(Rectangle())
                .frame(width: r.width, height: r.height).offset(x: r.minX, y: r.minY).gesture(drag { CropMath.moved($0, dx: $1, dy: $2, outline: outline) })
            ForEach(-1...1, id: \.self) { sx in
                ForEach(-1...1, id: \.self) { sy in
                    if sx != 0 || sy != 0 { handle(sx, sy, r) }
                }
            }
        }.frame(width: size.width, height: size.height, alignment: .topLeading).coordinateSpace(name: "crop")
    }
    private func handle(_ sx: Int, _ sy: Int, _ r: CGRect) -> some View {
        let corner = sx != 0 && sy != 0
        let w: CGFloat = corner ? 26 : sx == 0 ? max(r.width - 30, 10) : 16, h: CGFloat = corner ? 26 : sy == 0 ? max(r.height - 30, 10) : 16
        return ZStack {
            Color.clear
            if corner { Circle().fill(.white).frame(width: 11, height: 11).shadow(radius: 1.5) }
        }.frame(width: w, height: h).contentShape(Rectangle())
            .offset(x: r.midX + CGFloat(sx)*r.width/2 - w/2, y: r.midY + CGFloat(sy)*r.height/2 - h/2)
            .gesture(drag { CropMath.resized($0, sx: sx, sy: sy, dx: $1, dy: $2, ratio: ratio, outline: outline) })
            .accessibilityHidden(true)
    }
    private func drag(_ change: @escaping (CGRect, Double, Double) -> CGRect) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .named("crop"))
            .onChanged { g in
                let from = start ?? crop
                start = from
                crop = change(from, g.translation.width/size.width*shown.width, g.translation.height/size.height*shown.height)
            }
            .onEnded { _ in start = nil }
    }
}
