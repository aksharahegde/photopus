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

    let fingerprint: String
    let beside: URL
    let fallback: URL

    init(photo: URL, fingerprint: String, fallbackFolder: URL = Self.fallbackFolder) {
        self.fingerprint = fingerprint
        beside = photo.appendingPathExtension("photopus")
        fallback = fallbackFolder.appending(path: fingerprint + ".photopus")
    }

    static func fingerprint(of photo: URL) throws -> String {
        let data = try Data(contentsOf: photo, options: .mappedIfSafe)
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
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
        guard let data = try? Data(contentsOf: current),
              let version = try? JSONDecoder().decode(Version.self, from: data) else { return .damaged }
        guard version.schemaVersion <= EditDocumentState.currentSchemaVersion else { return .newer }
        guard let state = try? JSONDecoder().decode(EditDocumentState.self, from: data) else { return .damaged }
        return state.source?.fingerprint == fingerprint ? .edits(state) : .otherPhoto(state)
    }

    /// Saves in the background. `failed` runs only if neither place can be written.
    func save(_ state: EditDocumentState, failed: @escaping @Sendable () -> Void = {}) {
        Self.queue.async {
            do {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                let data = try encoder.encode(state)
                do {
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
