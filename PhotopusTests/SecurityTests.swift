import CoreGraphics
import Foundation
import Testing
@testable import Photopus

/// Files made to do harm. Every one has to open safely or be refused.
@MainActor @Suite(.serialized)
struct SecurityTests {
    private static func folder() throws -> URL {
        let url = Fixtures.folder.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private static func full(_ photo: Photo, _ data: Data) -> EditDocumentState {
        var s = EditDocumentState(globalAdjustments: .strong, localEdits: fourEdits)
        s.localEdits.append(LocalEdit(name: "Brush", mask: .brush(strokes: [BrushStroke(points: [CGPoint(x: 0.2, y: 0.2), CGPoint(x: 0.7, y: 0.6)], size: 0.1, hardness: 0.5, opacity: 1)]), adjustments: .strong))
        s.source = SourceInfo(fingerprint: Sidecar.fingerprint(of: data), width: 1, height: 1)
        s.dynamicRange = .hdr
        s.lensBlur = LensBlur(enabled: true, mode: .auto, intensity: 60, manualGeometry: .newRadial, highlightBoost: 20)
        s.monochrome.enabled = true
        s.vignette = Vignette(enabled: true, intensity: 50)
        s.crop = Crop().adapted(to: 5, "3:2", in: photo.size)
        return s
    }

    /// Every number in the file replaced, all at once and by turns, with something absurd.
    @Test(arguments: [1e300, -1e300, 1e18]) func absurdNumbers(_ value: Double) async throws {
        let folder = try Self.folder(), url = folder.appending(path: "a.jpg")
        try FileManager.default.copyItem(at: Fixtures.hdr, to: url)
        let data = try Data(contentsOf: url), encoder = JSONEncoder(), state = Self.full(try Photo(url: url), data)
        var seen = 0
        func spoil(_ x: Any, _ only: Int?) -> Any {
            if let d = x as? [String: Any] { return Dictionary(uniqueKeysWithValues: d.sorted { $0.key < $1.key }.map { ($0.key, ["schemaVersion", "source"].contains($0.key) ? $0.value : spoil($0.value, only)) }) }
            if let a = x as? [Any] { return a.map { spoil($0, only) } }
            guard let n = x as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return x }
            seen += 1
            return only == nil || seen % 3 == only ? value as Any : x
        }
        let json = try JSONSerialization.jsonObject(with: encoder.encode(state))
        for only in [nil, 0, 1, 2] as [Int?] {
            seen = 0
            try JSONSerialization.data(withJSONObject: spoil(json, only)).write(to: Sidecar(photo: url, fingerprint: Sidecar.fingerprint(of: data), folder: folder).file)
            let editor = Editor()
            await editor.load(url, editsFolder: folder)
            let photo = try #require(editor.photo)
            #expect(editor.state.localEdits.count == 5, "the file was read")
            _ = await photo.subject.find(in: photo)
            _ = await photo.depth.find(in: photo)
            for mode in [LensBlur.Mode.auto, .radial] {
                editor.change("Mode") { $0.lensBlur.mode = mode; $0.lensBlur.enabled = true }
                let pixels = CanvasMetalView.compose(photo, editor.state, viewport: Viewport(), canvas: CGSize(width: 300, height: 200), margin: 24, headroom: 1).pixels()
                #expect(pixels.allSatisfy { $0.isFinite })
            }
        }
    }

    /// The limits must never change what someone made with the app itself.
    @Test func ownEditsStayAsTheyAre() throws {
        let photo = try Photo(url: Fixtures.hdr), state = Self.full(photo, Data())
        #expect(state.checked == state)
        #expect(state.crop.checked(in: photo.size) == state.crop)
    }

    @Test func tooManyEdits() throws {
        let folder = try Self.folder(), url = folder.appending(path: "a.jpg"), sidecar = Sidecar(photo: url, fingerprint: "x", folder: folder)
        let edit = LocalEdit(name: "", mask: .subject)
        var state = EditDocumentState(localEdits: [edit, edit])
        try JSONEncoder().encode(state).write(to: sidecar.file)
        guard case .otherPhoto(let two) = sidecar.load() else { Issue.record("not read"); return }
        #expect(Set(two.localEdits.map(\.id)).count == 2, "no two edits with one id")
        state.localEdits = Array(repeating: edit, count: EditDocumentState.mostEdits + 1)
        try JSONEncoder().encode(state).write(to: sidecar.file)
        #expect(sidecar.load() == .damaged)
    }

    /// Reading any of these to the end would hang the app or fill the memory.
    @Test(.timeLimit(.minutes(1))) func endlessFiles() throws {
        let folder = try Self.folder(), photo = folder.appending(path: "a.jpg"), sidecar = Sidecar(photo: photo, fingerprint: "x", folder: folder)
        for link in [photo, sidecar.file] { try FileManager.default.createSymbolicLink(at: link, withDestinationURL: URL(filePath: "/dev/zero")) }
        #expect(sidecar.load() == .damaged)
        #expect(throws: PhotoError.damaged) { try Photo(url: photo) }
        for file in [photo, sidecar.file] { try FileManager.default.removeItem(at: file); #expect(mkfifo(file.path, 0o600) == 0) }
        #expect(sidecar.load() == .damaged)
        #expect(throws: PhotoError.damaged) { try Photo(url: photo) }
        try FileManager.default.removeItem(at: sidecar.file)
        #expect(FileManager.default.createFile(atPath: sidecar.file.path, contents: nil))
        #expect(truncate(sidecar.file.path, off_t(Sidecar.mostBytes) + 1) == 0)
        #expect(sidecar.load() == .damaged)
    }

    /// Saving replaces a planted link and leaves what it points to alone.
    @Test func plantedLink() throws {
        let folder = try Self.folder(), photo = folder.appending(path: "a.jpg"), victim = folder.appending(path: "victim")
        try Data().write(to: photo)
        try Data("precious".utf8).write(to: victim)
        let sidecar = Sidecar(photo: photo, fingerprint: "x", folder: folder)
        try FileManager.default.createSymbolicLink(at: sidecar.file, withDestinationURL: victim)
        sidecar.save(EditDocumentState())
        Sidecar.waitForSaves()
        #expect(try Data(contentsOf: victim) == Data("precious".utf8))
        #expect(try Data(contentsOf: sidecar.file).count > 100)
    }

    /// A small file that claims billions of pixels is refused from its header alone.
    @Test func claimsToBeGigantic() throws {
        let url = Fixtures.folder.appending(path: "gigantic.bmp")
        func little(_ n: UInt32) -> Data { withUnsafeBytes(of: n.littleEndian) { Data($0) } }
        var file = Data("BM".utf8) + little(1000) + little(0) + little(62) + little(40) + little(60000) + little(60000)
        file += Data([1, 0, 1, 0]) + little(0) + little(0) + little(0) + little(0) + little(2) + little(0) + little(0) + little(0xFFFFFF) + Data(count: 1000)
        try file.write(to: url)
        #expect(throws: PhotoError.tooLarge) { try Photo(url: url) }
    }

    /// A rarely used format, also when it is called .jpg.
    @Test func unusualFormats() throws {
        let tga = Data([0, 0, 2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 2, 0, 2, 0, 24, 0]) + Data(count: 12), pbm = Data("P6 2 2 255\n".utf8) + Data(count: 12)
        for (name, data, error) in [("a.tga", tga, PhotoError.unsupported), ("b.jpg", pbm, .damaged)] {
            let url = Fixtures.folder.appending(path: name)
            try data.write(to: url)
            #expect(throws: error) { try Photo(url: url) }
        }
    }
}
