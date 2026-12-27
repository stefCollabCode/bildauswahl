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

/// Rechnet mit Anteilen des Bildes (0 bis 1, Ursprung oben links).
enum CropMath {
    static let smallest = 0.05
    static func moved(_ r: CGRect, dx: Double, dy: Double) -> CGRect {
        CGRect(x: min(max(r.minX + dx, 0), 1 - r.width), y: min(max(r.minY + dy, 0), 1 - r.height), width: r.width, height: r.height)
    }
    /// `sx`, `sy`: welche Kante gezogen wird (-1 links/oben, 1 rechts/unten, 0 keine). `ratio` ist Breite/Höhe in Anteilen.
    static func resized(_ r: CGRect, sx: Int, sy: Int, dx: Double, dy: Double, ratio: Double?) -> CGRect {
        guard let ratio else {
            var x0 = r.minX, x1 = r.maxX, y0 = r.minY, y1 = r.maxY
            if sx < 0 { x0 = min(max(x0 + dx, 0), x1 - smallest) }
            if sx > 0 { x1 = max(min(x1 + dx, 1), x0 + smallest) }
            if sy < 0 { y0 = min(max(y0 + dy, 0), y1 - smallest) }
            if sy > 0 { y1 = max(min(y1 + dy, 1), y0 + smallest) }
            return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
        }
        // Mit festem Verhältnis bleibt die gegenüberliegende Ecke stehen.
        let roomX = sx < 0 ? r.maxX : 1 - r.minX, roomY = sy < 0 ? r.maxY : 1 - r.minY
        let wish = sx != 0 ? r.width + Double(sx)*dx : (r.height + Double(sy)*dy)*ratio
        let largest = min(roomX, roomY*ratio)
        let w = min(max(wish, min(largest, max(smallest, smallest*ratio))), largest), h = w/ratio
        return CGRect(x: sx < 0 ? r.maxX - w : r.minX, y: sy < 0 ? r.maxY - h : r.minY, width: w, height: h)
    }
    /// Größter Ausschnitt mit diesem Verhältnis, möglichst um dieselbe Mitte.
    static func fitted(_ r: CGRect, ratio: Double) -> CGRect {
        let w = min(1, ratio), h = w/ratio
        return CGRect(x: min(max(r.midX - w/2, 0), 1 - w), y: min(max(r.midY - h/2, 0), 1 - h), width: w, height: h)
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
    @Published private(set) var looks = [Look: CGImage]()
    @Published private(set) var failed = false
    @Published var asking = false
    @Published private(set) var waving = false
    private(set) var saved = PhotoEdit()
    private var base: CGImage?
    private var rendering = false
    private var stale = false
    private var last: PhotoEdit?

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
        url = nil; base = nil; image = nil; last = nil; looks = [:]; failed = false; showOriginal = false; asking = false; zoom = 1
    }
    /// Immer nur eine Berechnung gleichzeitig; danach gilt der neueste Stand der Regler.
    private func refresh() {
        guard let base, let current = url else { return }
        guard !rendering else { stale = true; return }
        rendering = true; stale = false
        var wanted = showOriginal ? PhotoEdit() : edit
        if tab == .crop, !showOriginal { wanted.crop = PhotoEdit.full }
        guard wanted != last else { rendering = false; return }
        last = wanted
        let job = wanted
        Task {
            let result = await Task.detached(priority: .userInitiated) { Darkroom.render(base, job) }.value
            rendering = false
            if url == current { image = result ?? image }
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
    /// Verhältnis in Anteilen, wie `CropMath` es braucht.
    var unitRatio: Double? {
        if ratio == .original { return 1 }
        return ratio.value.map { (portrait ? 1/$0 : $0)/frameRatio }
    }
    func choose(_ next: CropRatio) {
        ratio = next
        if let unitRatio { edit.crop = CropMath.fitted(edit.crop, ratio: unitRatio) }
    }
    func turnFrame() { portrait.toggle(); if let unitRatio { edit.crop = CropMath.fitted(edit.crop, ratio: unitRatio) } }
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
    func rotate() { portrait.toggle(); edit.rotateLeft() }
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
                        .overlay { CropFrame(crop: $session.edit.crop, ratio: session.unitRatio, size: size) }
                        .frame(width: geo.size.width, height: geo.size.height)
                } else {
                    ScrollView([.horizontal, .vertical], showsIndicators: session.zoom > 1) {
                        Image(decorative: image, scale: 1).resizable()
                            .frame(width: size.width*session.zoom, height: size.height*session.zoom)
                            .frame(minWidth: geo.size.width, minHeight: geo.size.height)
                    }.scrollDisabled(session.zoom == 1)
                }
            } else if session.failed {
                ContentUnavailableView("Dieses Bild lässt sich nicht bearbeiten", systemImage: "photo.badge.exclamationmark")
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
            }.contentShape(Rectangle()).onTapGesture(count: 2) { session.edit[knob] = knob.standard }
                .help("Doppelklick setzt den Regler zurück")
            Slider(value: Binding(get: { session.edit[knob] }, set: { session.edit[knob] = $0 }), in: knob.range).labelsHidden()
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
    @State private var start: CGRect?

    var body: some View {
        let r = CGRect(x: crop.minX*size.width, y: crop.minY*size.height, width: crop.width*size.width, height: crop.height*size.height)
        ZStack(alignment: .topLeading) {
            Path { p in p.addRect(CGRect(origin: .zero, size: size)); p.addRect(r) }
                .fill(.black.opacity(0.55), style: FillStyle(eoFill: true)).allowsHitTesting(false)
            Path { p in
                for t in [1.0/3, 2.0/3] {
                    p.move(to: CGPoint(x: r.minX + r.width*t, y: r.minY)); p.addLine(to: CGPoint(x: r.minX + r.width*t, y: r.maxY))
                    p.move(to: CGPoint(x: r.minX, y: r.minY + r.height*t)); p.addLine(to: CGPoint(x: r.maxX, y: r.minY + r.height*t))
                }
            }.stroke(.white.opacity(0.5), lineWidth: 0.7).allowsHitTesting(false)
            Rectangle().strokeBorder(.white, lineWidth: 1.5).contentShape(Rectangle())
                .frame(width: r.width, height: r.height).offset(x: r.minX, y: r.minY).gesture(drag { CropMath.moved($0, dx: $1, dy: $2) })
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
            .gesture(drag { CropMath.resized($0, sx: sx, sy: sy, dx: $1, dy: $2, ratio: ratio) })
            .accessibilityHidden(true)
    }
    private func drag(_ change: @escaping (CGRect, Double, Double) -> CGRect) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .named("crop"))
            .onChanged { g in
                let from = start ?? crop
                start = from
                crop = change(from, g.translation.width/size.width, g.translation.height/size.height)
            }
            .onEnded { _ in start = nil }
    }
}
