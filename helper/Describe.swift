import Foundation
import FoundationModels
import ImageIO

// Kleines Hilfsprogramm: schlägt kurze Bildunterschriften für ein Foto vor. Es benutzt das Modell von Apple auf diesem Mac, das Foto verlässt ihn nicht.
// Ein eigenes Programm, weil es das neueste SDK braucht, die App aber auch auf älteren Systemen läuft.
// Aufruf: Describe [schon gezeigte Vorschläge …], das Foto kommt über die Standardeingabe. Je Zeile ein Vorschlag.
// Ende mit 0 = gut, 3 = Apple Intelligence ist aus, 4 = Modell lädt noch, 5 = dieser Mac kann es nicht, 6 = zu diesem Foto kein Vorschlag, 1 = anderer Fehler.

@main struct Describe {
    static func main() async {
        let model = SystemLanguageModel.default, old = CommandLine.arguments.dropFirst()
        switch model.availability {
        case .available: break
        case .unavailable(.appleIntelligenceNotEnabled): exit(3)
        case .unavailable(.modelNotReady): exit(4)
        default: exit(5)
        }
        guard model.supportsLocale(Locale(identifier: "de_DE")) else { exit(5) }
        guard let data = try? FileHandle.standardInput.readToEnd(), let source = CGImageSourceCreateWithData(data as CFData, nil), let photo = CGImageSourceCreateImageAtIndex(source, 0, nil) else { exit(1) }
        let session = LanguageModelSession(model: model, instructions: """
            Du schreibst Bildunterschriften für ein privates Fotobuch. Du schreibst natürliches, fehlerfreies Deutsch.
            Nenne nur, was auf dem Foto wirklich zu sehen ist. Rate keine Namen, Orte, Verwandtschaft, Anlässe oder Gefühle. Beschreibe Menschen nur allgemein und nie nach ihrem Aussehen.
            """)
        let wish = """
            Schreibe drei verschiedene Bildunterschriften für dieses Foto. Jede hat zwei bis sechs Wörter und nennt das Wichtigste im Bild, zum Beispiel wie „Boote im kleinen Hafen“ oder „Abendlicht über den Feldern“.
            Schreibe jede in eine eigene Zeile, ohne Nummer, ohne Anführungszeichen und ohne Punkt am Ende. Schreibe sonst nichts.
            """
        // Nennt man dem Modell nur die alten Vorschläge, schreibt es sie wieder ab. Ein anderer Blick auf das Foto bringt neue.
        let views = ["das Licht und die Farben", "Einzelheiten im Vordergrund", "den Hintergrund und den Himmel", "das, was gerade geschieht", "die Tageszeit und das Wetter"]
        let more = old.isEmpty ? "" : "\nAchte diesmal vor allem auf \(views[(old.count/3 - 1 + views.count) % views.count]). Schreibe fünf statt drei. Benutze keine dieser Unterschriften noch einmal: " + old.joined(separator: "; ")
        let options = GenerationOptions(samplingMode: .random(probabilityThreshold: 0.9), temperature: old.isEmpty ? 0.5 : 0.9)
        do { print(try await session.respond(to: Prompt { Attachment(photo); wish + more }, options: options).content) }
        catch let error as LanguageModelError {
            FileHandle.standardError.write(Data("\(error)\n".utf8))
            switch error { case .guardrailViolation, .refusal: exit(6); default: exit(1) }
        }
        catch { FileHandle.standardError.write(Data("\(error)\n".utf8)); exit(1) }
    }
}
