import SwiftUI

/// Ein aufgeschlagenes Fotobuch, in dem nacheinander Fotos erscheinen. Der rote Kreis markiert den Liebling.
struct BookMark: View {
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    @State private var visible = 0
    @State private var ring = 0.0
    /// Lage auf der Doppelseite und Farben von Himmel und Berg.
    private static let photos: [(box: CGRect, sky: [Color], hill: Color)] = [
        (CGRect(x: 12, y: 12, width: 86, height: 62), [Color(red: 0.36, green: 0.62, blue: 0.86), Color(red: 0.98, green: 0.80, blue: 0.62)], Color(red: 0.20, green: 0.42, blue: 0.38)),
        (CGRect(x: 12, y: 80, width: 40, height: 38), [Color(red: 0.98, green: 0.72, blue: 0.40), Color(red: 0.93, green: 0.45, blue: 0.42)], Color(red: 0.45, green: 0.22, blue: 0.36)),
        (CGRect(x: 58, y: 80, width: 40, height: 38), [Color(red: 0.52, green: 0.78, blue: 0.80), Color(red: 0.86, green: 0.94, blue: 0.86)], Color(red: 0.32, green: 0.55, blue: 0.36)),
        (CGRect(x: 122, y: 12, width: 86, height: 106), [Color(red: 0.30, green: 0.38, blue: 0.68), Color(red: 0.96, green: 0.62, blue: 0.56)], Color(red: 0.16, green: 0.22, blue: 0.40))]
    var body: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 5).fill(Color(red: 0.24, green: 0.36, blue: 0.50)).frame(width: 228, height: 136).offset(x: -4, y: -3)
            HStack(spacing: 0) { page(.leading); page(.trailing) }
            ForEach(Self.photos.indices, id: \.self) { i in
                let p = Self.photos[i], on = reducedMotion || i < visible
                Canvas { c, size in
                    c.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(Gradient(colors: p.sky), startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
                    var hill = Path()
                    hill.move(to: CGPoint(x: 0, y: size.height)); hill.addLine(to: CGPoint(x: 0, y: size.height*0.75)); hill.addLine(to: CGPoint(x: size.width*0.35, y: size.height*0.45))
                    hill.addLine(to: CGPoint(x: size.width*0.58, y: size.height*0.70)); hill.addLine(to: CGPoint(x: size.width*0.78, y: size.height*0.55)); hill.addLine(to: CGPoint(x: size.width, y: size.height*0.8)); hill.addLine(to: CGPoint(x: size.width, y: size.height))
                    c.fill(hill, with: .color(p.hill))
                }.frame(width: p.box.width, height: p.box.height).scaleEffect(on ? 1 : 1.25).opacity(on ? 1 : 0).offset(x: p.box.minX, y: p.box.minY + (on ? 0 : -14))
            }
            PencilCircle().trim(from: 0, to: reducedMotion ? 1 : ring).stroke(Color(red: 0.88, green: 0.25, blue: 0.19), style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
                .frame(width: 58, height: 54).rotationEffect(.degrees(-8)).offset(x: 136, y: 36)
        }.frame(width: 220, height: 130, alignment: .topLeading).accessibilityHidden(true)
        .task(id: reducedMotion) {
            if reducedMotion { visible = Self.photos.count; ring = 1; return }
            visible = 0; ring = 0
            do {
                for count in 1...Self.photos.count {
                    try await Task.sleep(for: .milliseconds(170))
                    withAnimation(.spring(duration: 0.45, bounce: 0.25)) { visible = count }
                }
                try await Task.sleep(for: .milliseconds(450))
                withAnimation(.easeInOut(duration: 0.58)) { ring = 1 }
            } catch { return }
        }
    }
    /// Papier mit einem Schatten zur Buchmitte hin.
    private func page(_ side: HorizontalAlignment) -> some View {
        Rectangle().fill(Color.white).overlay {
            LinearGradient(stops: [.init(color: .black.opacity(0.18), location: 0), .init(color: .clear, location: 0.16)], startPoint: side == .leading ? .trailing : .leading, endPoint: side == .leading ? .leading : .trailing)
        }.frame(width: 110, height: 130)
    }
}

/// Erster Bildschirm: sagt in drei Schritten, wie aus Fotos ein Buch wird.
struct WelcomeView: View {
    let choose: () -> Void
    let photos: () -> Void
    static let steps = [("photo.on.rectangle", "Fotos öffnen", "Aus einem Ordner oder der Fotos-App. Deine Originale bleiben unverändert."),
                        ("checkmark.circle", "Lieblinge auswählen", "Klicke bei jedem Foto, das ins Buch soll, auf den Kreis."),
                        ("book.closed", "Buch gestalten", "Die App verteilt die Fotos auf Seiten. Danach änderst du, was du möchtest.")]
    var body: some View {
        ViewThatFits(in: [.horizontal, .vertical]) {
            VStack(spacing: 26) { BookMark(); heading; HStack(alignment: .top, spacing: 26) { steps(170, stacked: true) }; buttons }
            VStack(spacing: 18) { BookMark(); heading; VStack(alignment: .leading, spacing: 12) { steps(300, stacked: false) }; buttons }
            VStack(spacing: 14) { heading; buttons }
        }.padding(24)
    }
    private var heading: some View {
        Text("Aus deinen Fotos wird ein Fotobuch").font(.title.bold()).multilineTextAlignment(.center).accessibilityAddTraits(.isHeader)
    }
    private func steps(_ width: Double, stacked: Bool) -> some View {
        ForEach(Self.steps.indices, id: \.self) { i in
            let (icon, title, text) = Self.steps[i]
            GuideStep(icon: icon, title: "\(i + 1). \(title)", text: text, stacked: stacked).frame(width: width, alignment: stacked ? .center : .leading)
        }
    }
    private var buttons: some View {
        HStack(spacing: 12) {
            Button("Fotoordner öffnen …", action: choose).buttonStyle(.borderedProminent)
            Button("Aus Fotos-App …", action: photos)
        }.controlSize(.large).fixedSize()
    }
}
