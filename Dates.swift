import ImageIO
import SwiftUI

// Aufnahmedatum: lesen, nach Tagen gruppieren und Tage zur Auswahl hinzufügen.

/// Schreibweise der Aufnahmezeit in Fotodateien.
let exifDates: DateFormatter = {
    let parser = DateFormatter()
    parser.locale = Locale(identifier: "en_US_POSIX")
    parser.dateFormat = "yyyy:MM:dd HH:mm:ss"
    return parser
}()
func captureDate(_ info: [CFString: Any]) -> Date? {
    let exif = info[kCGImagePropertyExifDictionary] as? [CFString: Any]
    guard let raw = (exif?[kCGImagePropertyExifDateTimeOriginal] ?? exif?[kCGImagePropertyExifDateTimeDigitized]) as? String else { return nil }
    return exifDates.date(from: raw)
}
/// Das selbst festgelegte Datum geht vor.
func captureDate(_ url: URL) -> Date? { PhotoNotes.shared[url]?.date ?? captureDate(file: url) }
/// Nur was in der Datei steht.
func captureDate(file url: URL) -> Date? {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
          let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { return nil }
    return captureDate(info)
}

/// Früheste zuerst, Bilder ohne Datum ans Ende. Bei Gleichstand bleibt die bisherige Reihenfolge.
func sortedByDate(_ files: [URL], _ dates: [URL: Date]) -> [URL] {
    files.enumerated().sorted {
        let a = dates[$0.element] ?? .distantFuture, b = dates[$1.element] ?? .distantFuture
        return a == b ? $0.offset < $1.offset : a < b
    }.map(\.element)
}

struct CaptureDay: Identifiable {
    /// Beginn des Tages; nil sammelt Bilder ohne Aufnahmedatum.
    let day: Date?
    var photos: [URL]
    var id: Date { day ?? .distantFuture }
    var title: String { day?.formatted(date: .complete, time: .omitted) ?? "Ohne Aufnahmedatum" }
}
func captureDays(_ files: [URL], _ dates: [URL: Date], calendar: Calendar = .current) -> [CaptureDay] {
    var result = [CaptureDay]()
    for url in sortedByDate(files, dates) {
        let day = dates[url].map(calendar.startOfDay(for:))
        if let last = result.last, last.day == day { result[result.count-1].photos.append(url) }
        else { result.append(CaptureDay(day: day, photos: [url])) }
    }
    return result
}

/// Liest die Daten erst, wenn sie gebraucht werden, und im Hintergrund.
@MainActor final class CaptureDates: ObservableObject {
    @Published private(set) var values = [URL: Date]()
    @Published private(set) var loading = false
    private var files: [URL]?
    private var worker: Task<Void, Never>?

    /// Liest ein einzelnes Foto neu, nachdem sein Datum festgelegt wurde.
    func renew(_ url: URL) {
        guard let all = files, let known = all.first(where: { $0.standardizedFileURL.path == url.standardizedFileURL.path }) else { return }
        if loading { files = nil; load(all) } else { values[known] = captureDate(known) }
    }
    func load(_ next: [URL]) {
        guard files != next else { return }
        worker?.cancel(); files = next; values = [:]; loading = true
        worker = Task { [weak self] in
            let reader = Task.detached(priority: .userInitiated) {
                var found = [URL: Date]()
                for url in next {
                    if Task.isCancelled { break }
                    autoreleasepool { if let date = captureDate(url) { found[url] = date } }
                }
                return found
            }
            let found = await withTaskCancellationHandler { await reader.value } onCancel: { reader.cancel() }
            guard !Task.isCancelled else { return }
            self?.values = found; self?.loading = false
        }
    }
}

struct DatePanel: View {
    @ObservedObject var dates: CaptureDates
    let photos: [URL]
    let picked: (URL) -> Bool
    let accept: ([URL]) -> Void
    let close: () -> Void
    @State private var chosen = Set<Date>()

    var body: some View {
        let days = captureDays(photos, dates.values)
        let added = days.filter { chosen.contains($0.id) }.flatMap(\.photos).filter { !picked($0) }
        return VStack(alignment: .leading, spacing: 14) {
            Text("Nach Aufnahmedatum auswählen").font(.title2.bold())
            Text("Alle Fotos der angekreuzten Tage kommen zu deiner Auswahl dazu.").foregroundStyle(.secondary)
            if dates.loading {
                ProgressView("Aufnahmedaten werden gelesen …").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(days) { entry in row(entry) }.listStyle(.bordered)
            }
            HStack {
                Button(chosen.count == days.count ? "Keinen Tag" : "Alle Tage") {
                    chosen = chosen.count == days.count ? [] : Set(days.map(\.id))
                }.disabled(dates.loading || days.isEmpty)
                Spacer()
                Button("Abbrechen", action: close).keyboardShortcut(.cancelAction)
                Button(added.count == 1 ? "1 Foto hinzufügen" : "\(added.count) Fotos hinzufügen") { accept(added) }
                    .keyboardShortcut(.defaultAction).disabled(dates.loading || added.isEmpty)
            }
        }.padding(24).frame(width: 480, height: 460)
    }
    private func row(_ entry: CaptureDay) -> some View {
        let already = entry.photos.filter(picked).count
        return Toggle(isOn: Binding(get: { chosen.contains(entry.id) },
                                    set: { if $0 { chosen.insert(entry.id) } else { chosen.remove(entry.id) } })) {
            HStack {
                Text(entry.title)
                Spacer()
                if already > 0 { Text("\(already) schon gewählt").foregroundStyle(.secondary) }
                Text(entry.photos.count == 1 ? "1 Foto" : "\(entry.photos.count) Fotos").monospacedDigit()
            }
        }.toggleStyle(.checkbox).padding(.vertical, 2)
    }
}
