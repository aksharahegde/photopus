import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The photos beside one, for File ▸ Previous Photo and Next Photo. See docs/phases/phase-42.md.
enum PhotoFolder {
    /// In Finder's name order. Nil past either end.
    static func neighbour(of url: URL, by step: Int) -> URL? {
        let folder = url.deletingLastPathComponent(), keys: [URLResourceKey] = [.contentTypeKey, .isRegularFileKey]
        guard let all = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else { return nil }
        // Only what the system can decode: an SVG or a PSD-like file would fail to open.
        let readable = Set(CGImageSourceCopyTypeIdentifiers() as? [String] ?? [])
        var photos = all.filter {
            let values = try? $0.resourceValues(forKeys: Set(keys))
            guard values?.isRegularFile == true, let type = values?.contentType else { return false }
            return readable.contains(type.identifier) || type.conforms(to: .rawImage)
        }
        photos.sort { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        let name = url.lastPathComponent
        guard let i = photos.firstIndex(where: { $0.lastPathComponent == name }), photos.indices.contains(i + step) else { return nil }
        return photos[i + step].standardizedFileURL
    }
}

extension Editor {
    /// The folder is listed off the main thread: it may be large, or on a network.
    func goToNeighbour(_ step: Int) async {
        guard let url, photo != nil, painting == nil, wantsURL == nil else { return }
        let next = await Task.detached(priority: .userInitiated) { PhotoFolder.neighbour(of: url, by: step) }.value
        guard url == self.url else { return }
        guard let next else {
            return showNote(step < 0 ? "This is the first photo in the folder" : "This is the last photo in the folder")
        }
        wantsURL = next
    }
}
