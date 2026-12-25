import CoreGraphics
import Foundation

/// Lädt Bilder auf eigenen, begrenzten Warteschlangen. Dateien können beim Lesen lange blockieren,
/// etwa wenn iCloud sie erst holen muss. Das darf weder andere Bilder noch den Rest der App aufhalten.
enum Loading {
    private static func queue(_ count: Int) -> OperationQueue {
        let q = OperationQueue()
        q.maxConcurrentOperationCount = count; q.qualityOfService = .userInitiated
        return q
    }
    private static let small = queue(4), large = queue(2), waiting = queue(4)

    /// Die Datei liegt nur in der Cloud und wird beim Lesen erst geladen.
    static func isRemote(_ url: URL) -> Bool {
        var info = stat()
        return lstat(url.path, &info) == 0 && info.st_flags & UInt32(SF_DATALESS) != 0
    }

    /// Dauert ein Bild ungewöhnlich lange, bekommt die Warteschlange solange einen Platz dazu.
    private final class Relief: @unchecked Sendable {
        private static let lock = NSLock()
        private var finished = false, extra = false
        func watch(_ queue: OperationQueue) {
            DispatchQueue.global().asyncAfter(deadline: .now() + 3) {
                Self.lock.withLock {
                    guard !self.finished, queue.maxConcurrentOperationCount < 32 else { return }
                    self.extra = true; queue.maxConcurrentOperationCount += 1
                }
            }
        }
        func finish(_ queue: OperationQueue) {
            Self.lock.withLock { finished = true; if extra { extra = false; queue.maxConcurrentOperationCount -= 1 } }
        }
    }
    private final class Box<T>: @unchecked Sendable { var value: T? }

    /// Liefert nil, wenn die Aufgabe abgebrochen wurde, bevor sie an der Reihe war.
    static func run<T: Sendable>(_ url: URL, big: Bool = false, _ job: @escaping @Sendable () -> T?) async -> T? {
        let box = Box<T>()
        let queue = isRemote(url) ? waiting : big ? large : small
        let operation = BlockOperation {
            let relief = Relief()
            relief.watch(queue); defer { relief.finish(queue) }
            box.value = autoreleasepool { job() }
        }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (c: CheckedContinuation<T?, Never>) in
                operation.completionBlock = { c.resume(returning: box.value) }
                queue.addOperation(operation)
            }
        } onCancel: { operation.cancel() }
    }
}
