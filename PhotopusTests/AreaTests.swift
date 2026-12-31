import CoreImage
import Foundation
import Testing
@testable import Photopus

/// Sky, water and land.
@MainActor @Suite(.serialized)
struct AreaTests {
    /// Sky in the top third, water bottom left, land everywhere else.
    private static let scene = (0..<90 * 90).map { i in i / 90 < 30 ? 0 : i / 90 >= 60 && i % 90 < 45 ? 1 : 2 }
    private let edits = [LocalEdit(name: "Sky", mask: .sky, adjustments: .init(exposure: -1)), LocalEdit(name: "Water", mask: .water, adjustments: .init(exposure: 1)),
                         LocalEdit(name: "Land", mask: .land, adjustments: .init(saturation: -60))]

    private func photo(_ url: URL = Fixtures.jpeg, _ areas: [Int] = scene) throws -> Photo {
        let photo = try Photo(url: url)
        photo.areas.set(areas, 90, 90)
        return photo
    }

    private func open(_ url: URL, in edits: URL) async -> Editor {
        let editor = Editor()
        await editor.load(url, editsFolder: edits)
        return editor
    }

    private func folder() -> URL { Fixtures.folder.appending(path: UUID().uuidString) }

    /// A real photo with some sky. Nil without the model or the photos.
    private func skyPhoto() async throws -> URL? {
        for url in Fixtures.real {
            let photo = try Photo(url: url)
            if await photo.areas.find(in: photo), photo.areas.share(.sky) > 0.1 { return url }
        }
        return nil
    }

    @Test func smallPatchesJoinWhatIsAroundThem() {
        var raw = Self.scene
        for (x, y) in [(20, 10), (21, 10), (20, 11)] { raw[y * 90 + x] = 1 } // "water" in the sky
        raw[89 * 90 + 89] = 0 // "sky" in a corner of the land
        #expect(raw != Self.scene && AreaMasks.withoutIslands(raw, 90) == Self.scene)
        var large = Self.scene
        for y in 5..<15 { for x in 5..<15 { large[y * 90 + x] = 1 } }
        #expect(AreaMasks.withoutIslands(large, 90) == large, "a real pond stays")
        let all = [Int](repeating: 2, count: 100)
        #expect(AreaMasks.withoutIslands(all, 10) == all)
    }

    @Test func theyAddUpToTheWholePhoto() throws {
        let photo = try photo()
        for extent in [photo.proxy(for: .init()).image.extent, CGRect(origin: .zero, size: photo.size)] {
            let masks = try [Mask.sky, .water, .land].map { try #require(photo.mask($0, in: extent)) }
            let values = masks.map { $0.pixels(fit: CGSize(width: 240, height: 160)) }
            let isWhole = values[0].indices.filter { $0 % 4 == 0 }.allSatisfy { abs(values[0][$0] + values[1][$0] + values[2][$0] - 1) < 0.01 }
            #expect(isWhole)
            #expect(masks[0].pixel(0.5, 0.9)[0] > 0.99 && masks[1].pixel(0.2, 0.1)[0] > 0.99 && masks[2].pixel(0.8, 0.1)[0] > 0.99)
        }
        #expect(abs(photo.areas.share(.sky) - 1 / 3) < 0.01 && abs(photo.areas.share(.water) - 1 / 6) < 0.01 && abs(photo.areas.share(.land) - 0.5) < 0.01)
    }

    @Test func withoutSkyASkyEditDoesNothing() throws {
        let photo = try photo(Fixtures.jpeg, [Int](repeating: 2, count: 90 * 90)), extent = CGRect(origin: .zero, size: photo.size)
        #expect(photo.mask(.sky, in: extent) == nil && photo.mask(.water, in: extent) == nil && photo.mask(.subject, in: extent) == nil)
        #expect(try #require(photo.mask(.land, in: extent)).pixel(0.5, 0.5)[0] > 0.999)
        let s = EditDocumentState(localEdits: [edits[0]]), same = Renderer.shared.graded(photo, s, size: .preview) === photo.proxy(for: s).image
        #expect(same)
    }

    @Test(arguments: [Fixtures.jpeg, Fixtures.hdr]) func theExportMatches(_ url: URL) throws {
        let photo = try photo(url)
        var s = EditDocumentState(localEdits: edits)
        s.dynamicRange = photo.isHDR ? .hdr : .sdr
        let size = CGSize(width: 240, height: 160), preview = Renderer.shared.finished(photo, s, size: .preview, headroom: 1)
        let full = Renderer.shared.finished(photo, s, size: .full, headroom: 1).shrunk(to: preview.extent)
        let errors = zip(preview.pixels(fit: size), full.pixels(fit: size)).map { abs(pow(max($0, 0), 1 / 2.2) - pow(max($1, 0), 1 / 2.2)) }.sorted()
        #expect(errors.reduce(0, +) / Float(errors.count) < 0.005 && errors[errors.count * 99 / 100] < 0.025)
    }

    @Test func keptPicturesFollowWhenAreasAreFound() throws {
        let photo = try Photo(url: Fixtures.jpeg), s = EditDocumentState(localEdits: edits)
        photo.keepFinished(s, headroom: 1)
        let before = Renderer.shared.finished(photo, s, size: .preview, headroom: 1).pixels()
        #expect(photo.keptFinished(s, headroom: 1) != nil)
        photo.areas.set(Self.scene, 90, 90)
        #expect(photo.keptFinished(s, headroom: 1) == nil)
        #expect(Renderer.shared.finished(photo, s, size: .preview, headroom: 1).pixels() != before)
    }

    /// 0.9 opens files that say 1, and leaves those that say 2 alone.
    @Test func onlyFilesWithTheseMasksAreNewer() async throws {
        let edits = folder(), editor = await open(Fixtures.jpeg, in: edits)
        func version() throws -> Int {
            Sidecar.waitForSaves()
            let files = try FileManager.default.contentsOfDirectory(at: edits, includingPropertiesForKeys: nil).filter { $0.pathExtension == "photopus" }
            let data = try Data(contentsOf: #require(files.first))
            return try JSONDecoder().decode(EditDocumentState.self, from: data).schemaVersion
        }
        editor.addEdit(.subject)
        #expect(try version() == 1)
        for mask in [Mask.sky, .water, .land] {
            editor.addEdit(mask)
            #expect(try version() == 2)
            let again = await open(Fixtures.jpeg, in: edits)
            let isSame = again.state == editor.state && !again.isLocked
            #expect(isSame)
            editor.undo()
            #expect(try version() == 1)
        }
        editor.undo()
        #expect(await !open(Fixtures.jpeg, in: edits).isEdited)
    }

    @Test func looksOnlyWhenAnEditNeedsIt() async throws {
        let editor = await open(Fixtures.jpeg, in: folder())
        editor.addEdit(.newRadial)
        #expect(!editor.isLookingForAreas && editor.search(for: .sky) == .finding && editor.search(for: .newRadial) == .found)
        editor.addEdit(.sky)
        #expect(editor.isLookingForAreas)
        for _ in 0..<600 where editor.areas == .finding { try await Task.sleep(for: .milliseconds(50)) }
        #expect(editor.search(for: .sky) == .missing, "the drawn test picture has no sky")
    }

    @Test func realPhotos() async throws {
        for url in Fixtures.real {
            let photo = try Photo(url: url), t = ContinuousClock.now
            guard await photo.areas.find(in: photo) else { print("value areas: no model"); return }
            let time = Int((ContinuousClock.now - t) / .milliseconds(1)), shares = [Mask.sky, .water, .land].map(photo.areas.share)
            print("value areas \(url.lastPathComponent): \(time) ms, sky \(Int(shares[0] * 100)) water \(Int(shares[1] * 100)) land \(Int(shares[2] * 100))")
            #expect(abs(shares.reduce(0, +) - 1) < 1e-9)
        }
    }

    /// Reopened, a Sky edit finds the sky by itself, and an export made at once has it too.
    @Test func reopeningAndExportingFindTheSky() async throws {
        guard let url = try await skyPhoto() else { return }
        let edits = folder(), first = await open(url, in: edits)
        first.addEdit(.sky)
        first.change("Exposure") { $0.localEdits[0].adjustments.exposure = -2 }
        Sidecar.waitForSaves()
        let editor = await open(url, in: edits), early = Fixtures.folder.appending(path: "\(UUID()).jpg"), late = Fixtures.folder.appending(path: "\(UUID()).jpg"), plain = Fixtures.folder.appending(path: "\(UUID()).jpg")
        await editor.export(to: early)
        for _ in 0..<600 where editor.areas == .finding { try await Task.sleep(for: .milliseconds(50)) }
        #expect(editor.search(for: .sky) == .found)
        await editor.export(to: late)
        #expect(try Data(contentsOf: early) == Data(contentsOf: late))
        try Renderer.shared.write(#require(editor.photo), .init(), .init(), to: plain)
        #expect(try Data(contentsOf: early) != Data(contentsOf: plain))
    }
}
