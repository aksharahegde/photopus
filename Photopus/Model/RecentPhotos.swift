import AppKit
import CoreImage

/// The same list as File > Open Recent, with a small picture of each photo as it was last edited.
///
/// The pictures are our own because reading the photos would make macOS ask for access to Documents or a disk
/// as soon as the app starts, and hold up the screen until that is answered.
enum RecentPhotos {
    static let cleared = Notification.Name("PhotopusRecentPhotosCleared")
    static let folder = URL.cachesDirectory.appending(path: (Bundle.main.bundleIdentifier ?? "Photopus") + "/Recent Photos")
    /// Twice the 240 × 160 points of the welcome screen.
    private static let size = CGSize(width: 480, height: 320)
    /// One at a time, so clearing is never followed by a picture that was still being written.
    private static let queue = DispatchQueue(label: "Photopus.recent", qos: .utility)

    @MainActor static var all: [URL] { Array(NSDocumentController.shared.recentDocumentURLs.prefix(10)) }

    @MainActor static func clear() {
        NSDocumentController.shared.clearRecentDocuments(nil)
        queue.async { try? FileManager.default.removeItem(at: folder) }
        NotificationCenter.default.post(name: cleared, object: nil)
    }

    private static func file(for photo: URL, in folder: URL) -> URL {
        folder.appending(path: Sidecar.fingerprint(of: Data(photo.resolvingSymlinksInPath().path.utf8)) + ".jpg")
    }

    /// Saves how the photo looks now, and deletes the pictures of photos that have left the list.
    static func keepPicture(of photo: Photo, _ state: EditDocumentState, for url: URL, recent: [URL], in folder: URL = folder) async {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            queue.async {
                defer { done.resume() }
                let kept = Set(recent.map { file(for: $0, in: folder).lastPathComponent }), target = file(for: url, in: folder)
                for old in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where !kept.contains(old) {
                    try? FileManager.default.removeItem(at: folder.appending(path: old))
                }
                guard kept.contains(target.lastPathComponent) else { return }
                guard let data = Renderer.$isBackground.withValue(true, operation: { jpeg(photo, state) }) else { return }
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try? data.write(to: target, options: .atomic)
            }
        }
    }

    private static func jpeg(_ photo: Photo, _ state: EditDocumentState) -> Data? {
        let image = Renderer.shared.finished(photo, state, size: .preview, headroom: 1), extent = image.extent
        let scale = min(size.width / extent.width, size.height / extent.height, 1)
        let small = image.transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
            .applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: scale])
            .cropped(to: CGRect(x: 0, y: 0, width: max(1, (extent.width * scale).rounded(.down)), height: max(1, (extent.height * scale).rounded(.down))))
            .settingProperties([:]) // no location
        return Renderer.shared.background.jpegRepresentation(of: small, colorSpace: Renderer.displayP3)
    }

    /// Not on the main thread, because a sleeping disk or missing server can take many seconds to answer.
    static func look(for url: URL, in folder: URL = folder) async -> (exists: Bool, picture: CGImage?) {
        await withCheckedContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async {
                guard FileManager.default.fileExists(atPath: url.path) else { return done.resume(returning: (false, nil)) }
                let source = CGImageSourceCreateWithURL(file(for: url, in: folder) as CFURL, nil)
                done.resume(returning: (true, source.flatMap { CGImageSourceCreateImageAtIndex($0, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) }))
            }
        }
    }

    /// Where an arrow key goes. Up and down stay put when there is no photo there.
    static func index(from current: Int?, by step: Int, count: Int) -> Int? {
        guard count > 0 else { return nil }
        guard let current else { return 0 }
        return (0..<count).contains(current + step) ? current + step : current
    }
}
