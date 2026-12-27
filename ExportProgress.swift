import SwiftUI

/// Kopiert die Auswahl im Hintergrund und meldet, wie weit es ist.
@MainActor final class ExportJob: ObservableObject {
    @Published private(set) var running = false
    @Published private(set) var stopping = false
    @Published private(set) var done = 0
    @Published private(set) var total = 0
    private var work: Task<Void, Error>?

    /// Liefert `false`, wenn abgebrochen wurde. Dann bleibt kein halber Ordner zurück.
    func run(_ photos: [URL], to target: URL, best: URL?, edits: [URL: PhotoEdit]) async throws -> Bool {
        guard !running else { return false }
        running = true; stopping = false; done = 0; total = photos.count
        defer { running = false; stopping = false; work = nil }
        let copy = Task.detached(priority: .userInitiated) {
            try copySelection(photos, to: target, best: best, edits: edits) { count in
                DispatchQueue.main.async { [weak self] in self?.done = count }
            }
        }
        work = copy
        do { try await copy.value; return true } catch is CancellationError { return false }
    }
    func stop() { stopping = true; work?.cancel() }
}

/// Karte über den Bildern, solange exportiert wird.
struct ExportCard: View {
    @ObservedObject var job: ExportJob
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(job.stopping ? "Export wird abgebrochen …" : job.total == 1 ? "Bild wird exportiert …" : "Bilder werden exportiert …").font(.headline)
                Spacer()
                if job.total > 1 { Text("\(job.done) von \(job.total)").monospacedDigit().foregroundStyle(.secondary) }
            }
            // Bei einem einzelnen Bild gibt es keine Zwischenschritte, dann läuft der Balken einfach durch.
            Group {
                if job.total > 1 { ProgressView(value: Double(min(job.done, job.total)), total: Double(job.total)) } else { ProgressView() }
            }.progressViewStyle(.linear).accessibilityLabel("Exportfortschritt").accessibilityValue("\(job.done) von \(job.total)")
            HStack {
                Text("Danach öffnet sich der neue Ordner.").font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Abbrechen") { job.stop() }.disabled(job.stopping)
            }
        }
        .padding(16).frame(width: 340)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.separator))
        .shadow(color: .black.opacity(0.2), radius: 12, y: 4)
    }
}
