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

    // MARK: Phase 27, one scene map

    /// Vision's edge, when it drew one, replaces DETR's coarse label, and land still takes the rest.
    @Test func visionsEdgeIsUsed() throws {
        let photo = try Photo(url: Fixtures.jpeg), guide = photo.plain(fullSize: false).extent
        // Vision says the sky reaches 40% down; DETR's label says a third.
        let drawn = CIImage.white.cropped(to: CGRect(x: 0, y: guide.height * 0.6, width: guide.width, height: guide.height * 0.4))
            .composited(over: CIImage.black.cropped(to: guide))
        photo.areas.set(Self.scene, 90, 90, drawn: [drawn, nil])
        for extent in [photo.proxy(for: .init()).image.extent, CGRect(origin: .zero, size: photo.size)] {
            let masks = try [Mask.sky, .water, .land].map { try #require(photo.mask($0, in: extent)) }
            #expect(masks[0].pixel(0.55, 0.63)[0] > 0.9, "Vision's sky, below DETR's")
            #expect(masks[0].pixel(0.55, 0.55)[0] < 0.1)
            #expect(masks[2].pixel(0.55, 0.63)[0] < 0.1 && masks[2].pixel(0.55, 0.55)[0] > 0.9)
            let values = masks.map { $0.pixels(fit: CGSize(width: 120, height: 80)) }
            #expect(values[0].indices.filter { $0 % 4 == 0 }.allSatisfy { abs(values[0][$0] + values[1][$0] + values[2][$0] - 1) < 0.01 })
        }
    }

    /// The subject keeps its own edge, and sky and water together are at most 1, so no pixel is edited twice or missed.
    @Test func sharesNeverOverlap() {
        let e = CGRect(x: 0, y: 0, width: 4, height: 4)
        func grey(_ v: Double) -> CIImage { Fixtures.color(v, v, v).cropped(to: e) }
        func share(_ own: Double, _ other: Double, _ subject: Double) -> Float { Kernels.areaShare(grey(own), grey(other), grey(subject)).pixel(0.5, 0.5)[0] }
        #expect(abs(share(1, 0, 0.3) - 0.7) < 0.01, "the subject takes its part")
        #expect(abs(share(1, 1, 0) - 0.5) < 0.01, "sky and water split a pixel both claim")
        #expect(abs(share(0.4, 0.2, 0) - 0.4) < 0.01, "no overlap, no change")
        #expect(abs(share(0.8, 0.6, 0.5) - 0.8 / 1.4 * 0.5) < 0.01)
    }

    @Test func splitSkiesAreSeparatePatches() {
        // Sky left and right of a tree that reaches the top, and a small patch.
        let areas = (0..<90 * 90).map { i -> Int in
            let x = i % 90, y = i / 90
            return y < 30 && (x < 30 || x >= 60) ? 0 : y < 3 && x == 45 ? 0 : 2
        }
        let patches = AreaMasks.patches(of: 0, in: areas, 90)
        #expect(patches.map(\.count) == [900, 900, 3])
        #expect(AreaMasks.patches(of: 1, in: areas, 90).isEmpty)
    }

    @Test func agreement() {
        let label = (0..<100).map { $0 < 50 }, size = CGRect(x: 0, y: 0, width: 10, height: 10)
        let same = CIImage.white.cropped(to: CGRect(x: 0, y: 5, width: 10, height: 5)).composited(over: CIImage.black.cropped(to: size))
        let none = CIImage.black.cropped(to: size)
        #expect(AreaMasks.agreement(same, with: label, 10, 10) > 0.95)
        #expect(AreaMasks.agreement(none, with: label, 10, 10) == 0)
    }

    // MARK: Phase 30, plants, buildings and ground

    @Test func labelsGoToTheirParts() {
        for (kinds, area) in [([187], 0), ([148, 155, 178], 1), ([184, 193, 119, 64], 3),
                              ([128, 197, 151, 171, 175, 176, 177, 199, 112, 180, 181, 161, 95, 166], 4),
                              ([154, 159, 194, 125, 198, 192, 149, 191, 147, 144, 145, 118, 190, 200], 5), ([1, 3, 9, 185, 189], 2)] as [([Int32], Int)] {
            #expect(kinds.allSatisfy { AreaMasks.area(of: $0) == area }, "\(kinds) → \(area)")
        }
    }

    /// A small roof on the horizon is its own patch now. It must not join the sky around it, as it would if parts joined like sky.
    @Test func skyAndWaterStayAsTheyWere() {
        var raw = Self.scene
        for y in 30..<33 { for x in 40..<44 { raw[y * 90 + x] = 4 } } // a roof under the sky, 0.15% of the photo
        for y in 40..<60 { for x in 50..<90 { raw[y * 90 + x] = 3 } } // trees, 10%
        raw[5 * 90 + 5] = 5 // "ground" in the sky
        let areas = AreaMasks.areas(raw, 90), before = AreaMasks.withoutIslands(raw.map { min($0, 2) }, 90)
        #expect(areas.map { $0 < 2 ? $0 : 2 } == before, "sky and water exactly as with three areas")
        #expect(areas[31 * 90 + 41] == 2, "the roof joins the land around it, not the sky")
        #expect(areas[50 * 90 + 70] == 3, "real trees stay")
        #expect(areas[5 * 90 + 5] == 0)
    }

    @Test func partsShareWhatLandLeaves() {
        let e = CGRect(x: 0, y: 0, width: 4, height: 4)
        func grey(_ v: Double) -> CIImage { Fixtures.color(v, v, v).cropped(to: e) }
        func share(_ own: Double, _ a: Double, _ b: Double, land: Double, subject: Double) -> Float {
            Kernels.partShare(grey(own), grey(a), grey(b), grey(land), grey(subject)).pixel(0.5, 0.5)[0]
        }
        #expect(abs(share(1, 0, 0, land: 1, subject: 0) - 1) < 0.01)
        #expect(abs(share(1, 1, 0, land: 0.8, subject: 0.3) - 0.25) < 0.01, "split with another part, in what is left of the land")
        #expect(abs(share(0.5, 0.2, 0.1, land: 1, subject: 0) - 0.5) < 0.01, "no overlap, no change")
        #expect(share(1, 0, 0, land: 0.2, subject: 0.5) < 0.01, "the subject and the sky came first")
    }

    /// Sky top third, water bottom left, then plants, buildings and ground in the land.
    private static let parts = scene.enumerated().map { i, area in area != 2 ? area : i % 90 < 60 ? 3 : i / 90 < 60 ? 4 : 5 }

    @Test func partsAddUpWithTheRest() throws {
        let photo = try photo(Fixtures.jpeg, Self.parts)
        for extent in [photo.proxy(for: .init()).image.extent, CGRect(origin: .zero, size: photo.size)] {
            let masks = try [Mask.sky, .water, .plants, .buildings, .ground, .land].map { try #require(photo.mask($0, in: extent)) }
            let values = masks.map { $0.pixels(fit: CGSize(width: 120, height: 80)) }
            let pixels = values[0].indices.filter { $0 % 4 == 0 }
            #expect(pixels.allSatisfy { i in (0..<5).map { values[$0][i] }.reduce(0, +) < 1.01 }, "never more than 1")
            #expect(pixels.allSatisfy { i in abs(values[0][i] + values[1][i] + values[5][i] - 1) < 0.01 }, "Land is still all but sky and water")
            #expect(masks[2].pixel(0.3, 0.5)[0] > 0.99 && masks[3].pixel(0.8, 0.5)[0] > 0.99 && masks[4].pixel(0.8, 0.1)[0] > 0.99)
            #expect(masks[2].pixel(0.8, 0.5)[0] < 0.01 && masks[2].pixel(0.5, 0.9)[0] < 0.01, "plants stay out of buildings and sky")
        }
        #expect(abs(photo.areas.share(.plants) - 2250 / 8100) < 0.01 && abs(photo.areas.share(.land) - 0.5) < 0.01)
    }

    @Test func aPartWithoutSkyOrWaterIsNotWhite() throws {
        let photo = try photo(Fixtures.jpeg, (0..<90 * 90).map { $0 % 90 < 45 ? 3 : 2 }), extent = CGRect(origin: .zero, size: photo.size)
        let plants = try #require(photo.mask(.plants, in: extent))
        #expect(plants.pixel(0.2, 0.5)[0] > 0.99 && plants.pixel(0.8, 0.5)[0] < 0.01)
        #expect(photo.mask(.buildings, in: extent) == nil && photo.areas.share(.buildings) == 0, "none, so Add Edit disables it")
        #expect(try #require(photo.mask(.land, in: extent)).pixel(0.8, 0.5)[0] > 0.999)
    }

    /// Until their edges are drawn, the parts have no mask, so the edit shows it is still looking; sky and water need not wait.
    @Test func partsWaitForTheirEdges() throws {
        let photo = try Photo(url: Fixtures.jpeg), extent = CGRect(origin: .zero, size: photo.size)
        photo.areas.set(Self.parts, 90, 90, arePartsDrawn: false)
        #expect(photo.mask(.plants, in: extent) == nil && photo.mask(.sky, in: extent) != nil && photo.areas.share(.plants) > 0)
        #expect(!photo.known.parts)
    }

    /// 1.3 says "newer" for 5 rather than failing to read the new masks, also with Dehaze, which says 4.
    @Test func filesWithPartsSayFive() async throws {
        let edits = folder(), editor = await open(Fixtures.jpeg, in: edits)
        func version() throws -> Int {
            Sidecar.waitForSaves()
            let files = try FileManager.default.contentsOfDirectory(at: edits, includingPropertiesForKeys: nil).filter { $0.pathExtension == "photopus" }
            return try JSONDecoder().decode(EditDocumentState.self, from: Data(contentsOf: #require(files.first))).schemaVersion
        }
        editor.addEdit(.plants)
        #expect(try version() == 5)
        editor.change("Dehaze") { $0.globalAdjustments.dehaze = 20 }
        #expect(try version() == 5)
        let again = await open(Fixtures.jpeg, in: edits)
        #expect(again.state.localEdits.map(\.mask) == [.plants] && !again.isLocked)
        editor.undo()
        editor.undo()
        #expect(try version() == 1)
    }

    /// On real photos, with the model and Vision's segmenter: everything adds up, and the subject, sky, water and parts never overlap.
    @Test func realPhotosAddUp() async throws {
        for url in Fixtures.real {
            let photo = try Photo(url: url)
            _ = await photo.subject.find(in: photo)
            let start = ContinuousClock.now
            guard await photo.areas.find(in: photo) else { print("value scene: no model"); return }
            let found = ContinuousClock.now
            #expect(await photo.areas.findParts(in: photo))
            print("value scene \(url.lastPathComponent): found in \(found - start), parts in \(ContinuousClock.now - found)")
            let extent = photo.proxy(for: .init()).image.extent, size = CGSize(width: 160, height: 120)
            let none = [Float](repeating: 0, count: Int(size.width * size.height) * 4)
            // A photo without water has no Water mask.
            let masks = [Mask.sky, .water, .land].map { photo.mask($0, in: extent)?.pixels(fit: size) ?? none }
            let subject = photo.mask(.subject, in: extent)?.pixels(fit: size) ?? none
            let parts = [Mask.plants, .buildings, .ground].map { photo.mask($0, in: extent)?.pixels(fit: size) ?? none }
            let sums = masks[0].indices.filter { $0 % 4 == 0 }.map { masks[0][$0] + masks[1][$0] + masks[2][$0] }
            let overlap = masks[0].indices.filter { $0 % 4 == 0 }.map { i in subject[i] + masks[0][i] + masks[1][i] + parts.map { $0[i] }.reduce(0, +) }.max() ?? 0
            let shares = [Mask.sky, .water, .plants, .buildings, .ground].map { "\($0.title.lowercased()) \(Int(photo.areas.share($0) * 100))%" }.joined(separator: " ")
            print("value scene \(url.lastPathComponent): \(shares), all together at most \(overlap)")
            #expect(sums.allSatisfy { abs($0 - 1) < 0.01 })
            #expect(overlap < 1.02)
        }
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
