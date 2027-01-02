import Foundation
import UniformTypeIdentifiers

/// The photos beside one, for File ▸ Previous Photo and Next Photo. See docs/phases/phase-42.md.
enum PhotoFolder {
    /// In Finder's name order. Nil past either end.
    static func neighbour(of url: URL, by step: Int) -> URL? {
        let folder = url.deletingLastPathComponent(), keys: [URLResourceKey] = [.contentTypeKey, .isRegularFileKey]
        guard let all = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else { return nil }
        var photos = all.filter {
            let values = try? $0.resourceValues(forKeys: Set(keys))
            return values?.isRegularFile == true && values?.contentType?.conforms(to: .image) == true
        }
        photos.sort { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        let name = url.lastPathComponent
        guard let i = photos.firstIndex(where: { $0.lastPathComponent == name }), photos.indices.contains(i + step) else { return nil }
        return photos[i + step].standardizedFileURL
    }
}

extension Editor {
    func goToNeighbour(_ step: Int) {
        guard let url, photo != nil else { return }
        guard let next = PhotoFolder.neighbour(of: url, by: step) else {
            return showNote(step < 0 ? "This is the first photo in the folder" : "This is the last photo in the folder")
        }
        wantsURL = next
    }
}
