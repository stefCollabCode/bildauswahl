import SwiftUI

// Der Weg vom vollen Ordner zum Fotobuch: aufräumen, bewerten, auswählen, Buch anlegen. Jeder Schritt geht auch einzeln und in jeder Reihenfolge.

struct PhotoSteps: Equatable {
    /// Serien und Unscharfes wurden in diesem Ordner durchgesehen.
    var tidied = false
    var rejected = 0
    var rated = false
    /// Die besten stehen gerade vorn.
    var ranked = false
    /// Läuft gerade eine Bewertung: wie viele von wie vielen.
    var progress: String?
    var picks = 0

    /// Der Schritt, der als Nächstes dran ist. Wer schon auswählt, wird nicht zurückgeschickt.
    var next: Int { picks > 0 ? 3 : !tidied ? 1 : !rated ? 2 : 3 }
    func done(_ step: Int) -> Bool { step == 1 ? tidied : step == 2 ? rated && progress == nil : false }
    static func title(_ step: Int) -> String { ["Aufräumen", "Bewerten", "Auswählen", "Fotobuch"][step - 1] }
    func text(_ step: Int) -> String {
        switch step {
        case 1: return !tidied ? "Doppelte aussortieren" : rejected > 0 ? "\(rejected) aussortiert" : "Erledigt"
        case 2: return progress ?? (!rated ? "Die besten nach vorn" : ranked ? "Die besten zuerst" : "Erledigt")
        case 3: return picks == 0 ? "Kreis anklicken" : picks == 1 ? "1 Foto" : "\(picks) Fotos"
        default: return "Buch anlegen"
        }
    }
    /// Hinweis unten links.
    var hint: String {
        if picks > 0 { return (picks == 1 ? "1 Foto" : "\(picks) Fotos") + " ausgewählt. Weiter geht es oben mit „Fotobuch“." }
        return next == 1 ? "Beginne mit „Aufräumen“: Die App findet fast gleiche und unscharfe Fotos."
            : next == 2 ? "Lass die Fotos bewerten, dann stehen die besten vorn."
            : "Klicke bei deinen Lieblingen auf den Kreis, um sie auszuwählen."
    }
}

/// Leiste mit den vier Schritten über den Fotos.
struct StepBar<Pick: View, Book: View>: View {
    let steps: PhotoSteps, width: Double
    /// Aufräumen und Bewerten gehen gerade nicht, etwa bei aussortierten Fotos.
    let canTidy: Bool, canRate: Bool
    @Binding var rating: Bool
    let tidy: () -> Void, choice: RateChoice
    @ViewBuilder let pick: Pick
    @ViewBuilder let book: Book

    /// Im schmalen Fenster fällt erst die zweite Zeile weg, dann steht die Zahl über dem Namen.
    private var full: Bool { width >= 740 }
    private var stacked: Bool { width < 600 }
    var body: some View {
        HStack(spacing: 4) {
            Button(action: tidy) { label(1) }.disabled(!canTidy).help("Fast gleiche und unscharfe Fotos durchsehen. Alles bleibt auf diesem Mac. · W")
            arrow
            Button { rating = true } label: { label(2) }.disabled(!canRate).help("Die KI gibt jedem Foto Punkte, die besten stehen dann vorn")
                .popover(isPresented: $rating, arrowEdge: .bottom) { choice }
            arrow
            Menu { pick } label: { label(3, menu: true) }.help("Alle Fotos auswählen, nach Datum auswählen oder die Auswahl aufheben")
            arrow
            Menu { book } label: { label(4, menu: true) }.help("Deine Auswahl in ein Fotobuch übernehmen")
        }.menuStyle(.button).menuIndicator(.hidden).buttonStyle(.plain)
            .padding(5).glassPanel().padding(.horizontal, 12).padding(.top, 8).padding(.bottom, 4)
    }
    @ViewBuilder private var arrow: some View {
        if !stacked { Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true) }
    }
    private func label(_ n: Int, menu: Bool = false) -> some View {
        let done = steps.done(n), now = steps.next == n
        let badge = ZStack {
            Circle().fill(done || now ? Color.accentColor : Color.primary.opacity(0.1))
            if done { Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(.white) }
            else { Text("\(n)").font(.callout.weight(.semibold)).foregroundStyle(now ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary)) }
        }.frame(width: 24, height: 24)
        let name = HStack(spacing: 4) {
            Text(PhotoSteps.title(n)).font(.callout.weight(now ? .semibold : .medium))
            if menu { Image(systemName: "chevron.down").font(.caption2.weight(.semibold)).foregroundStyle(.secondary) }
        }.lineLimit(1)
        return Group {
            if stacked { VStack(spacing: 3) { badge; name.minimumScaleFactor(0.8) }.frame(maxWidth: .infinity) }
            else {
                HStack(spacing: 9) {
                    badge
                    VStack(alignment: .leading, spacing: 1) { name; if full { Text(steps.text(n)).font(.caption).monospacedDigit().foregroundStyle(.secondary).lineLimit(1) } }
                    Spacer(minLength: 0)
                }
            }
        }.padding(.horizontal, stacked ? 4 : 10).padding(.vertical, 7)
            .background(now ? Color.accentColor.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 13, style: .continuous)).contentShape(Rectangle())
            .accessibilityElement(children: .ignore).accessibilityLabel("Schritt \(n): \(PhotoSteps.title(n))").accessibilityValue(steps.text(n))
    }
}

/// Welche KI bewertet, in einfachen Worten.
struct RateChoice: View {
    enum Way: Hashable { case none, vision, ai(Provider) }
    /// Was gerade gilt, `.none` ohne Bewertung.
    let now: Way
    let start: (Way) -> Void
    @State private var chosen: Way
    init(now: Way, start: @escaping (Way) -> Void) { self.now = now; self.start = start; _chosen = State(initialValue: now == .none ? .vision : now) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            PanelHead("Fotos bewerten")
            PanelNote("Die KI gibt jedem Foto Punkte, die besten stehen dann vorn. Ausgewählt wird dabei nichts, das machst du. Für KI gesperrte Fotos bleiben außen vor.")
            PanelPart("Auf diesem Mac, kostenlos")
            row(.vision, "apple.logo", "Apple Vision (empfohlen)", "Ohne Einrichtung. Achtet auf Bildaufbau und Gesamteindruck.")
            row(.ai(.local), Provider.local.icon, "LM Studio", "Mit Begründung. Braucht das Programm LM Studio.")
            Divider()
            PanelPart("Im Internet, kostet Geld")
            row(.ai(.claude), Provider.claude.icon, "Claude", "Mit Begründung. Sendet verkleinerte Fotos, braucht einen Schlüssel.")
            row(.ai(.openAI), Provider.openAI.icon, "OpenAI", "Mit Begründung. Sendet verkleinerte Fotos, braucht einen Schlüssel.")
            if now != .none { Divider(); row(.none, "nosign", "Ohne KI", "Punkte ausblenden und nach Dateiname sortieren.") }
            HStack {
                SettingsLink { Text("Schlüssel und Modelle …") }.buttonStyle(.link)
                Spacer(minLength: 12)
                Button(action) { start(chosen) }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }.padding(.top, 2)
        }.padding(18).frame(width: 350)
    }
    /// Bei den anderen Anbietern folgt noch ein Fenster mit Umfang und Kosten.
    private var action: String { switch chosen { case .none: return "Ausblenden"; case .vision: return "Bewerten"; case .ai: return "Weiter …" } }
    private func row(_ way: Way, _ icon: String, _ title: String, _ text: String) -> some View {
        let on = chosen == way
        return Button { chosen = way } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: on ? "largecircle.fill.circle" : "circle").foregroundStyle(on ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary)).padding(.top, 1)
                Image(systemName: icon).frame(width: 20).foregroundStyle(.secondary).padding(.top, 1)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.callout.weight(.medium))
                    Text(text).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityElement(children: .combine).accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }
}
