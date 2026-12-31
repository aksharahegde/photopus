import CryptoKit
import Foundation

/// Saves edits as a small JSON file beside the photo: `IMG_2041.jpg.photopus`.
/// If that folder is read-only, the file goes to Application Support, named by the photo's fingerprint.
struct Sidecar: Sendable {
    enum Found: Equatable {
        case nothing
        case edits(EditDocumentState)
        /// Made for a photo with different contents.
        case otherPhoto(EditDocumentState)
        /// Made by a newer version of Photopus. Must never be written to.
        case newer
        case damaged
    }

    static let fallbackFolder = URL.applicationSupportDirectory.appending(path: "Photopus/Edits")
    /// One queue for the whole app, so saves finish in order and quitting can wait for them.
    private static let queue = DispatchQueue(label: "Photopus.sidecar", qos: .utility)

    /// 300 brush strokes take about 1 MB.
    static let mostBytes = 50_000_000

    let fingerprint: String
    let photo: URL
    let beside: URL
    let fallback: URL

    init(photo: URL, fingerprint: String, fallbackFolder: URL = Self.fallbackFolder) {
        (self.fingerprint, self.photo) = (fingerprint, photo)
        beside = photo.appendingPathExtension("photopus")
        fallback = fallbackFolder.appending(path: fingerprint + ".photopus")
    }

    static func fingerprint(of photo: Data) -> String { SHA256.hash(data: photo).map { String(format: "%02x", $0) }.joined() }

    /// For a photo that is now somewhere else. Takes the edits along if they were left behind.
    func moved(to photo: URL) -> Sidecar {
        Self.waitForSaves()
        let new = Sidecar(photo: photo, fingerprint: fingerprint, fallbackFolder: fallback.deletingLastPathComponent())
        // Fails when the edits were moved too, which is fine.
        try? FileManager.default.moveItem(at: beside, to: new.beside)
        return new
    }

    /// The newest of the two possible files.
    private var current: URL? {
        func date(_ url: URL) -> Date? {
            try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date
        }
        return [beside, fallback].compactMap { url in date(url).map { (url, $0) } }.max { $0.1 < $1.1 }?.0
    }

    func load() -> Found {
        struct Version: Decodable { var schemaVersion: Int }
        guard let current else { return .nothing }
        // A link to a device or pipe would never end.
        guard let data = Data(contentsOfRegularFile: current, atMost: Self.mostBytes),
              let version = try? JSONDecoder().decode(Version.self, from: data) else { return .damaged }
        guard version.schemaVersion <= EditDocumentState.currentSchemaVersion else { return .newer }
        guard let state = try? JSONDecoder().decode(EditDocumentState.self, from: data), state.localEdits.count <= EditDocumentState.mostEdits else { return .damaged }
        return state.source?.fingerprint == fingerprint ? .edits(state.checked) : .otherPhoto(state.checked)
    }

    /// Saves in the background. `failed` runs only if neither place can be written.
    func save(_ state: EditDocumentState, failed: @escaping @Sendable () -> Void = {}) {
        Self.queue.async {
            do {
                let encoder = JSONEncoder()
                encoder.outputFormatting = .sortedKeys
                let data = try encoder.encode(state)
                do {
                    // No edits beside a photo that is gone.
                    guard FileManager.default.fileExists(atPath: photo.path) else { throw CocoaError(.fileNoSuchFile) }
                    try data.write(to: beside, options: .atomic)
                } catch {
                    try FileManager.default.createDirectory(at: fallback.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try data.write(to: fallback, options: .atomic)
                }
            } catch {
                failed()
            }
        }
    }

    /// Moves the current file aside, so nothing is lost when starting fresh.
    func backUp() {
        guard let current else { return }
        var target = current.appendingPathExtension("backup"), n = 2
        while FileManager.default.fileExists(atPath: target.path) {
            target = current.appendingPathExtension("backup\(n)")
            n += 1
        }
        // In a read-only folder this fails and the old file simply stays where it is.
        try? FileManager.default.moveItem(at: current, to: target)
    }

    static func waitForSaves() { queue.sync {} }
}

extension Data {
    /// Nil unless this is a normal file of a sensible size.
    init?(contentsOfRegularFile url: URL, atMost bytes: Int) {
        guard let values = try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true, let size = values.fileSize, size <= bytes, let data = try? Data(contentsOf: url) else { return nil }
        self = data
    }
}
