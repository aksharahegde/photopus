import CoreImage
import Foundation
import Testing
@testable import Photopus

/// What Auto learns, without any photo.
struct TasteRuleTests {
    private let beach = AutoFacts(middle: 0.5, sky: 0.3, water: 0.3, nature: 0.3, skyBlue: 0.5, skyLight: 1)
    private let portrait = AutoFacts(middle: -1, hasPerson: true, subjects: 1, subjectShare: 0.2, subjectDepth: 0.5, focus: CGPoint(x: 0.4, y: 0.6))

    private func sample(_ photo: String, _ facts: AutoFacts, exposure: Double = 0.3, temperature: Double = 8) -> Taste.Sample {
        Taste.Sample(photo: photo, features: Taste.features(facts), offset: LayerAdjustment(exposure: exposure, temperature: temperature))
    }

    private func taste(_ samples: [Taste.Sample]) -> Taste { var t = Taste(); samples.forEach { t.keep($0) }; return t }

    @Test func morePhotosThatAgreeMoveItFurther() {
        let one = taste([sample("a", beach)]).offset(for: beach, photo: "new")
        #expect(one.exposure == 0.1 && one.temperature == 2.7)
        let five = taste((0..<5).map { sample("\($0)", beach) }).offset(for: beach, photo: "new")
        #expect(abs(five.exposure - 0.21) < 1e-9 && five.temperature == 5.7)
        #expect(Taste().offset(for: beach, photo: "new") == LayerAdjustment())
    }

    @Test func anotherKindOfPhotoLearnsNothing() {
        let t = taste((0..<5).map { sample("\($0)", beach) })
        #expect(t.offset(for: portrait, photo: "new") == LayerAdjustment())
        // Only the beaches near this one count, and a photo you accepted as it was pulls back.
        let mixed = taste((0..<4).map { sample("\($0)", beach) } + [sample("p", portrait, exposure: -1)] + [sample("z", beach, exposure: 0, temperature: 0)])
        #expect(mixed.offset(for: beach, photo: "new").exposure < t.offset(for: beach, photo: "new").exposure)
        #expect(mixed.offset(for: beach, photo: "new").exposure > 0)
    }

    @Test func thePhotoItselfIsLeftOut() {
        #expect(taste([sample("a", beach)]).offset(for: beach, photo: "a") == LayerAdjustment())
    }

    @Test func limited() {
        let t = taste((0..<50).map { sample("\($0)", beach, exposure: 5, temperature: -90) })
        let o = t.offset(for: beach, photo: "new")
        #expect(o.exposure == 0.5 && o.temperature == -10)
        // Only the sliders it learns.
        var wild = sample("w", beach)
        wild.offset.shadowGrade = ToneGrade(hue: 0.5, saturation: 1)
        wild.offset.sharpening = 40
        let only = taste([wild]).offset(for: beach, photo: "new")
        #expect(only.shadowGrade == ToneGrade() && only.sharpening == 0)
    }

    private func base(auto: LayerAdjustment = .init(), before: LayerAdjustment = .init(), nudge: Taste.Estimate = .init()) -> Taste.Base {
        Taste.Base(facts: beach, auto: auto, before: before, nudge: nudge, generation: 0)
    }

    @Test func learnsOnlyFromSlidersThatWereFree() {
        #expect(Taste.offset(kept: LayerAdjustment(exposure: 0.5, sharpening: 20), base: base(auto: .init(exposure: 0.25))) == LayerAdjustment(exposure: 0.25))
        // Contrast you set before Auto is yours, not taste. Tint set before Auto keeps Auto off temperature too.
        let o = Taste.offset(kept: LayerAdjustment(contrast: 30, temperature: 0, tint: 5), base: base(auto: .init(temperature: 12), before: .init(contrast: 10, tint: 5)))
        #expect(o == LayerAdjustment())
        #expect(Taste.isFree(\.temperature, before: .init(tint: 5)) == false && Taste.isFree(\.exposure, before: .init(tint: 5)))
    }

    /// Keeping the nudge counts as the whole mean, so a taste you're happy with doesn't fade away.
    @Test func acceptingTheNudgeKeepsTheTaste() {
        var t = taste((0..<5).map { sample("\($0)", beach) })
        for i in 0..<20 {
            let e = t.estimate(for: beach, photo: "new\(i)"), kept = LayerAdjustment(exposure: e.nudge.exposure, temperature: e.nudge.temperature)
            t.keep(Taste.Sample(photo: "new\(i)", features: Taste.features(beach), offset: Taste.offset(kept: kept, base: base(nudge: e))))
        }
        #expect(abs(t.offset(for: beach, photo: "x").exposure - 0.21) < 1e-9)
    }

    @Test func onePerPhotoAndAtMost200() {
        var t = taste([sample("a", beach), sample("a", beach, exposure: -0.3)])
        #expect(t.samples.count == 1 && t.samples[0].offset.exposure == -0.3)
        (0..<250).forEach { t.keep(sample("\($0)", beach)) }
        let photos = t.samples.map(\.photo)
        #expect(photos.count == Taste.most && photos.last == "249" && !photos.contains("a"))
    }

    @Test(arguments: [1e300, -1e300, .infinity, -.infinity, .nan] as [Double]) func anyNumbers(_ v: Double) {
        let facts = AutoFacts(dark: v, middle: v, bright: v, sky: v, water: v, nature: v)
        let features = Taste.features(facts)
        #expect(features.allSatisfy { $0.isFinite })
        let o = taste([sample("a", facts, exposure: v, temperature: v), sample("b", beach)]).offset(for: facts, photo: "new")
        for (slider, limit) in Taste.sliders { #expect(o[keyPath: slider].isFinite && abs(o[keyPath: slider]) <= limit) }
    }
}

@MainActor
struct TasteMemoryTests {
    private let beach = AutoFacts(middle: 0.5, sky: 0.3, water: 0.3, nature: 0.3, skyBlue: 0.5, skyLight: 1)
    private func sample(_ photo: String) -> Taste.Sample { Taste.Sample(photo: photo, features: Taste.features(beach), offset: LayerAdjustment(exposure: 0.3)) }

    @Test func keptOnDiskUntilForgotten() {
        let file = Fixtures.folder.appending(path: "\(UUID())/Taste.json")
        let memory = Taste.Memory(file: file)
        memory.keep(sample("a"))
        #expect(Taste.Memory(file: file).taste == memory.taste && memory.taste.samples.count == 1)
        memory.forgetAll()
        #expect(!FileManager.default.fileExists(atPath: file.path) && Taste.Memory(file: file).taste == Taste())
    }

    @Test func offLearnsAndChangesNothing() {
        let memory = Taste.Memory(file: nil)
        memory.keep(sample("a"))
        memory.isOn = false
        memory.keep(sample("b"))
        #expect(memory.taste.samples.map(\.photo) == ["a"] && memory.estimate(for: beach, photo: "new") == Taste.Estimate())
    }

    @Test func aDamagedFileIsNoFile() throws {
        let file = Fixtures.folder.appending(path: "taste-\(UUID()).json")
        try Data("not json".utf8).write(to: file)
        #expect(Taste.Memory(file: file).taste == Taste())
    }
}

/// Learning while you edit.
@MainActor
struct TasteEditorTests {
    private let portrait = AutoFacts(middle: -2, hasPerson: true, subjects: 1, subjectShare: 0.2, subjectDepth: 0.5, focus: CGPoint(x: 0.4, y: 0.6))

    @Test func learnsFromWhatYouChangeAfterAuto() async throws {
        let editor = Editor(), edits = Fixtures.folder.appending(path: UUID().uuidString)
        await editor.load(Fixtures.jpeg, editsFolder: edits)
        editor.change("Contrast") { $0.globalAdjustments.contrast = 10 }
        #expect(editor.taste.taste.samples.isEmpty, "nothing before Auto")
        editor.applyAuto(portrait)
        let auto = editor.state.globalAdjustments
        editor.change("Exposure") { $0.globalAdjustments.exposure = auto.exposure + 0.3 }
        editor.change("Contrast") { $0.globalAdjustments.contrast = 40 }
        let learned = try #require(editor.taste.taste.samples.first)
        #expect(editor.taste.taste.samples.count == 1 && abs(learned.offset.exposure - 0.3) < 1e-9 && learned.offset.contrast == 0, "contrast was yours before Auto")

        // Undoing Auto takes it back, and redo brings it back.
        editor.undo(); editor.undo(); editor.undo()
        #expect(editor.taste.taste.samples.isEmpty)
        editor.redo(); editor.redo(); editor.redo()
        #expect(editor.taste.taste.samples == [learned])

        // So does going back to the original, even with Auto still in the undo history.
        editor.revert()
        editor.change("Shadows") { $0.globalAdjustments.shadows = 5 }
        #expect(editor.taste.taste.samples.isEmpty)
    }

    /// The second Auto is the one learned from, and undoing it goes back to the first.
    @Test func theLatestAutoCounts() async throws {
        let editor = Editor()
        await editor.load(Fixtures.jpeg, editsFolder: Fixtures.folder.appending(path: UUID().uuidString))
        editor.applyAuto(portrait)
        editor.change("Exposure") { $0.globalAdjustments.exposure = 0 }
        let first = try #require(editor.taste.taste.samples.first)
        let brighter = AutoFacts(middle: -3, hasPerson: true, subjects: 1, subjectShare: 0.2, subjectDepth: 0.5, focus: CGPoint(x: 0.4, y: 0.6))
        editor.applyAuto(brighter)
        #expect(editor.taste.taste.samples.first?.features == Taste.features(brighter))
        editor.undo()
        #expect(editor.taste.taste.samples == [first])
    }

    @Test func forgettingIsNotUndoneByTheNextEdit() async throws {
        let editor = Editor()
        await editor.load(Fixtures.jpeg, editsFolder: Fixtures.folder.appending(path: UUID().uuidString))
        editor.applyAuto(portrait)
        #expect(editor.taste.taste.samples.count == 1)
        editor.taste.forgetAll()
        editor.change("Shadows") { $0.globalAdjustments.shadows = 5 }
        #expect(editor.taste.taste.samples.isEmpty)
    }

    @Test func anotherPhotoGetsTheNudgeOnSlidersYouHaveNotSet() async throws {
        let editor = Editor(), edits = Fixtures.folder.appending(path: UUID().uuidString)
        await editor.load(Fixtures.jpeg, editsFolder: edits)
        editor.applyAuto(portrait)
        let plain = editor.state.globalAdjustments
        editor.change("Exposure") { $0.globalAdjustments.exposure += 0.3 }
        editor.change("Temperature") { $0.globalAdjustments.temperature += 9 }

        await editor.load(Fixtures.heif, editsFolder: edits)
        editor.change("Temperature") { $0.globalAdjustments.temperature = -4 }
        editor.applyAuto(portrait)
        let nudged = editor.state
        #expect(abs(nudged.globalAdjustments.exposure - plain.exposure - 0.1) < 1e-9, "one photo moves a third of the way")
        #expect(nudged.globalAdjustments.temperature == -4, "yours stays")
        editor.applyAuto(portrait)
        #expect(editor.state == nudged, "twice is the same as once")
        // Keeping the nudge counts as what the first photo said, not the shrunk nudge.
        #expect(editor.taste.taste.samples.count == 2 && abs(editor.taste.taste.samples[1].offset.exposure - 0.3) < 1e-9)
    }
}

/// Real photos and a made-up person who likes landscapes brighter and warmer than Auto does.
@Suite(.serialized)
struct TasteRealPhotoTests {
    @Test(.enabled(if: Fixtures.real.filter { $0.pathExtension.lowercased() == "jpg" }.count >= 8, "needs the test photos"))
    func learnsLandscapesAndLeavesPortraits() async throws {
        let photos = Fixtures.real.filter { $0.pathExtension.lowercased() == "jpg" }
        var facts: [AutoFacts] = []
        for url in photos { facts.append(await AutoFacts.look(at: try Photo(url: url))) }
        let split = photos.count * 6 / 11
        var taste = Taste()
        for (i, f) in facts.prefix(split).enumerated() {
            let likes = AutoEdit.kind(f) == .landscape ? LayerAdjustment(exposure: 0.3, temperature: 8) : LayerAdjustment()
            taste.keep(Taste.Sample(photo: "\(i)", features: Taste.features(f), offset: likes))
        }
        for (i, f) in facts.enumerated().dropFirst(split) {
            let o = taste.offset(for: f, photo: "new")
            print("value taste \(photos[i].lastPathComponent): \(AutoEdit.kind(f)) → exposure \(o.exposure) temperature \(o.temperature)")
            if AutoEdit.kind(f) == .landscape { #expect(o.exposure >= 0.15 && o.temperature >= 4, "\(photos[i].lastPathComponent)") }
            else { #expect(abs(o.exposure) < 0.03 && abs(o.temperature) < 0.8, "\(photos[i].lastPathComponent)") }
        }
    }
}
