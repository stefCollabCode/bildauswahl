import Photos
import SwiftUI

// Sucht in der Fotos-Mediathek nach Bildern eines Zeitraums. Es wird nur gelesen.

/// Beide Tage zählen ganz mit; vertauschte Eingaben werden richtig herum gelesen.
func dayRange(_ a: Date, _ b: Date, calendar: Calendar = .current) -> Range<Date> {
    let first = calendar.startOfDay(for: min(a, b)), last = calendar.startOfDay(for: max(a, b))
    return first..<(calendar.date(byAdding: .day, value: 1, to: last) ?? last.addingTimeInterval(86_400))
}

struct FoundPhoto: Identifiable, @unchecked Sendable {
    let asset: PHAsset
    var id: String { asset.localIdentifier }
}

extension PhotosImport {
    static func photos(in range: Range<Date>) -> [FoundPhoto] {
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "mediaType == %d AND creationDate >= %@ AND creationDate < %@",
                                        PHAssetMediaType.image.rawValue, range.lowerBound as NSDate, range.upperBound as NSDate)
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        var found = [FoundPhoto]()
        PHAsset.fetchAssets(with: options).enumerateObjects { asset, _, _ in found.append(FoundPhoto(asset: asset)) }
        return found
    }
}

/// Was im Zeitraum-Schritt eingestellt ist. Bleibt erhalten, wenn man zurückgeht.
struct PeriodChoice {
    var from = Calendar.current.date(byAdding: .month, value: -1, to: .now) ?? .now
    var to = Date.now
    var skipped = Set<String>()
    var range: Range<Date> { dayRange(from, to) }
}

struct PeriodPicker: View {
    @Binding var choice: PeriodChoice
    /// Bilder, die übernommen werden; leer, solange gesucht wird.
    @Binding var ids: [String]
    @State private var found = [FoundPhoto]()
    @State private var searching = true

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 16) {
                DatePicker("Von", selection: $choice.from, in: ...Date.now, displayedComponents: .date)
                DatePicker("Bis", selection: $choice.to, in: ...Date.now, displayedComponents: .date)
                Spacer()
                if searching { ProgressView().controlSize(.small) }
            }.fixedSize(horizontal: false, vertical: true)
            HStack {
                Text(searching ? "Suche Bilder …" : found.isEmpty ? "Keine Bilder in diesem Zeitraum" : "\(ids.count) von \(found.count) Bildern gewählt").font(.headline)
                Spacer()
                Button("Alle") { choice.skipped = []; update() }.disabled(searching || ids.count == found.count)
                Button("Keine") { choice.skipped = Set(found.map(\.id)); update() }.disabled(searching || ids.isEmpty)
            }
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 8)], spacing: 8) {
                    ForEach(found) { photo in
                        let on = !choice.skipped.contains(photo.id)
                        Button { if on { choice.skipped.insert(photo.id) } else { choice.skipped.remove(photo.id) }; update() } label: {
                            LibraryThumbnail(asset: photo.asset).opacity(on ? 1 : 0.4)
                                .overlay(alignment: .topTrailing) {
                                    Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.title3)
                                        .symbolRenderingMode(.palette).foregroundStyle(.white, on ? Color.accentColor : .white)
                                        .background(Circle().fill(.black.opacity(0.35)).padding(2)).padding(5)
                                }
                        }.buttonStyle(.plain)
                            .accessibilityLabel(photo.asset.creationDate?.formatted(date: .long, time: .shortened) ?? "Bild")
                            .accessibilityValue(on ? "Gewählt" : "Nicht gewählt")
                    }
                }.padding(2)
            }.frame(height: 320)
            Text("Klicke Bilder an, die du nicht importieren möchtest.").font(.caption).foregroundStyle(.secondary)
        }
        .task(id: choice.range) {
            searching = true; ids = []
            // Beim Tippen eines Datums nicht jede Zwischenstufe suchen.
            try? await Task.sleep(for: .milliseconds(300))
            if Task.isCancelled { return }
            let range = choice.range
            let result = await Task.detached(priority: .userInitiated) { PhotosImport.photos(in: range) }.value
            if Task.isCancelled { return }
            found = result; searching = false; update()
        }
    }
    private func update() { ids = found.map(\.id).filter { !choice.skipped.contains($0) } }
}

/// Kleine Vorschau direkt aus der Mediathek, ohne das Original zu laden.
private struct LibraryThumbnail: View {
    let asset: PHAsset
    @State private var image: NSImage?
    @State private var request: PHImageRequestID?

    var body: some View {
        Color.primary.opacity(0.06).aspectRatio(1, contentMode: .fit)
            .overlay { if let image { Image(nsImage: image).resizable().scaledToFill() } }
            .clipShape(RoundedRectangle(cornerRadius: 6)).contentShape(Rectangle())
            .onAppear {
                guard image == nil, request == nil else { return }
                let options = PHImageRequestOptions()
                options.deliveryMode = .opportunistic; options.resizeMode = .fast; options.isNetworkAccessAllowed = true
                request = PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: 240, height: 240), contentMode: .aspectFill, options: options) { result, _ in
                    if let result { image = result }
                }
            }
            .onDisappear {
                if let request { PHImageManager.default().cancelImageRequest(request) }
                request = nil
            }
    }
}
