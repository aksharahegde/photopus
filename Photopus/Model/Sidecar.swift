import CryptoKit
import Foundation

/// Saves the edits of a photo as a small JSON file in one folder for all photos. Nothing is written beside the photo.
/// The name says which photo it belongs to: `<fingerprint of its contents>-<fingerprint of its path>.photopus`.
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

    static let folder = URL.applicationSupportDirectory.appending(path: "Photopus/Edits")
    /// One queue for the whole app, so saves finish in order and quitting can wait for them.
    private static let queue = DispatchQueue(label: "Photopus.sidecar", qos: .utility)

    /// 300 brush strokes take about 1 MB.
    static let mostBytes = 50_000_000

    let fingerprint: String
    let photo: URL
    let folder: URL
    /// Where saving goes.
    let file: URL
    private let path: String, place: String
    /// Where the photo was before.
    private var earlier: [String] = []

    init(photo: URL, fingerprint: String, folder: URL = Self.folder) {
        (self.fingerprint, self.photo, self.folder) = (fingerprint, photo, folder)
        path = photo.resolvingSymlinksInPath().path
        place = String(Self.fingerprint(of: Data(path.utf8)).prefix(16))
        file = folder.appending(path: "\(fingerprint)-\(place).photopus")
    }

    static func fingerprint(of photo: Data) -> String { SHA256.hash(data: photo).map { String(format: "%02x", $0) }.joined() }

    /// What a file says about its photo.
    private struct Saved: Decodable {
        struct Source: Decodable { var fingerprint: String, places: [String]?, fileNumber: UInt64? }
        var source: Source?

        init?(_ file: URL) {
            guard let data = Data(contentsOfRegularFile: file, atMost: mostBytes), let saved = try? JSONDecoder().decode(Saved.self, from: data) else { return nil }
            self = saved
        }
    }

    /// The file with this photo's edits: its own, or else what is left from before the photo was moved or changed.
    private var current: URL? {
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasSuffix(".photopus") }
        func newest(_ files: [URL]) -> URL? { files.max { date($0) < date($1) } }
        let hasOwn = names.contains(file.lastPathComponent), number = fileNumber
        var same: [URL] = []
        let moved = names.filter { $0.hasPrefix(fingerprint + "-") && $0 != file.lastPathComponent }.map { folder.appending(path: $0) }.filter { other in
            guard let source = Saved(other)?.source, let places = source.places, let last = places.last, hasLeft(last) else { return false }
            // Back in an old place: later edits count only if they were made to this photo, not to a copy of it.
            guard !hasOwn || places.contains(path) else { return false }
            if !hasOwn, let number, source.fileNumber == number { same.append(other) }
            return true
        }
        // If a photo and its copy have both moved, the file's number tells which is which.
        return newest(same) ?? newest(moved + (hasOwn ? [file] : [])) ?? newest(names.filter { $0.hasSuffix("-\(place).photopus") }.map { folder.appending(path: $0) })
    }

    /// Stays the same when a file is renamed, or moved on the same disk.
    private var fileNumber: UInt64? { try? FileManager.default.attributesOfItem(atPath: path)[.systemFileNumber] as? UInt64 }

    private func date(_ url: URL) -> Date {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date) ?? .distantPast
    }

    /// Whether this photo is no longer at `old`. If it is still there, ours is a copy with edits of its own.
    private func hasLeft(_ old: String) -> Bool {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .fileResourceIdentifierKey]
        guard let old = try? URL(filePath: old).resourceValues(forKeys: keys), let ours = try? URL(filePath: path).resourceValues(forKeys: keys) else { return true }
        // Another photo took its place, or only capitals in the name changed.
        return old.fileSize != ours.fileSize || old.fileResourceIdentifier?.isEqual(ours.fileResourceIdentifier) == true
    }

    /// Adds where the photo has been, as its saved edits tell.
    func withPast() -> Sidecar {
        guard let source = current.flatMap({ Saved($0) })?.source, source.fingerprint == fingerprint else { return self }
        var new = self
        new.earlier = source.places ?? []
        return new
    }

    /// The same photo, now somewhere else.
    func moved(to photo: URL) -> Sidecar {
        var new = Sidecar(photo: photo, fingerprint: fingerprint, folder: folder)
        new.earlier = earlier + [path]
        return new
    }

    func load() -> Found {
        struct Version: Decodable { var schemaVersion: Int }
        guard let current else { return .nothing }
        // A link to a device or pipe would never end.
        guard let data = Data(contentsOfRegularFile: current, atMost: Self.mostBytes),
              let version = try? JSONDecoder().decode(Version.self, from: data) else { return .damaged }
        guard version.schemaVersion <= EditDocumentState.newestSchemaVersion else { return .newer }
        guard var state = try? JSONDecoder().decode(EditDocumentState.self, from: data), state.localEdits.count <= EditDocumentState.mostEdits else { return .damaged }
        state.schemaVersion = EditDocumentState.currentSchemaVersion
        state.source?.places = nil
        state.source?.fileNumber = nil
        return state.source?.fingerprint == fingerprint ? .edits(state.checked) : .otherPhoto(state.checked)
    }

    /// Saves in the background. `failed` runs if the folder cannot be written to.
    func save(_ state: EditDocumentState, failed: @escaping @Sendable () -> Void = {}) {
        Self.queue.async {
            do {
                var state = state
                state.source?.places = earlier.filter { $0 != path } + [path]
                state.source?.fileNumber = fileNumber
                if state.localEdits.contains(where: \.mask.needsAreas) { state.schemaVersion = 2 }
                if ([state.globalAdjustments] + state.localEdits.map(\.adjustments)).contains(where: { $0.noiseReduction != 0 }) { state.schemaVersion = 3 }
                if ([state.globalAdjustments] + state.localEdits.map(\.adjustments)).contains(where: { $0.dehaze != 0 }) { state.schemaVersion = 4 }
                // Last, because each overwrites the one before: 1.3 must call a file with Plants and Dehaze newer, not damaged.
                if state.localEdits.contains(where: { [.plants, .buildings, .ground].contains($0.mask) }) { state.schemaVersion = 5 }
                let encoder = JSONEncoder()
                encoder.outputFormatting = .sortedKeys
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                try encoder.encode(state).write(to: file, options: .atomic)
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
