import CoreGraphics
import Foundation
import Testing
@testable import Photopus

/// Taste in Auto's local edits, without any photo.
struct LocalTasteTests {
    private let portrait = AutoFacts(middle: -2, hasPerson: true, subjects: 1, subjectShare: 0.2, subjectDepth: 0.5, focus: CGPoint(x: 0.4, y: 0.6))
    private var softer: LayerAdjustment { var a = LayerAdjustment(); a.exposure = 0.4; return a }

    @Test func similarPhotosGetTheLocalNudgeOthersDont() {
        var taste = Taste()
        for i in 0..<3 { taste.keep(.init(photo: "\(i)", features: Taste.features(portrait), offset: LayerAdjustment(), local: ["background": softer])) }
        let e = taste.estimate(for: portrait, photo: "new")
        #expect(e.localMean["background"]?.exposure == 0.4 && e.localNudge["background"]?.exposure == 0.24, "three photos go 60% of the way")
        #expect(e.localNudge["subject"] == nil, "nothing said about it")
        #expect(taste.estimate(for: AutoFacts(middle: 0.5, sky: 0.3, nature: 0.5), photo: "new").localNudge.isEmpty, "a landscape")
    }

    /// Photos that say nothing about an edit don't count towards it, either way.
    @Test func onlyPhotosWithTheEditCount() {
        var taste = Taste()
        taste.keep(.init(photo: "a", features: Taste.features(portrait), offset: LayerAdjustment(), local: ["background": softer]))
        taste.keep(.init(photo: "b", features: Taste.features(portrait), offset: LayerAdjustment()))
        let e = taste.estimate(for: portrait, photo: "new")
        #expect(e.localMean["background"]?.exposure == 0.4 && e.localNudge["background"]?.exposure == 0.13)
    }

    @Test func onlyAutosOwnEditsThatAreStillOn() throws {
        let fresh = AutoEdit.plan(portrait, for: EditDocumentState())
        let base = Taste.Base(facts: portrait, auto: fresh.globalAdjustments, before: LayerAdjustment(), nudge: Taste.Estimate(), generation: 0, autoEdits: Taste.autoEdits(fresh))
        var kept = fresh.localEdits
        let i = try #require(kept.firstIndex { $0.mask == .background })
        kept[i].adjustments.exposure += 0.3
        #expect(abs((Taste.localOffsets(kept: kept, base: base)?["background"]?.exposure ?? 0) - 0.3) < 1e-9)
        kept[i].opacity = 0.5
        let halved = Taste.localOffsets(kept: kept, base: base)?["background"]?.exposure ?? 0
        #expect(abs(halved - ((fresh.localEdits[i].adjustments.exposure + 0.3) * 0.5 - fresh.localEdits[i].adjustments.exposure)) < 1e-9, "opacity scales what it does")
        kept[i].opacity = 0
        #expect(Taste.localOffsets(kept: kept, base: base)?["background"] == nil, "faded to nothing is hidden, not a taste for less")
        kept[i].opacity = 1
        kept[i].isEnabled = false
        #expect(Taste.localOffsets(kept: kept, base: base)?["background"] == nil, "hidden")
        kept[i].isEnabled = true
        kept[i].isAuto = nil
        #expect(Taste.localOffsets(kept: kept, base: base)?["background"] == nil, "yours now")
        #expect(Taste.localOffsets(kept: kept.filter { $0.mask != .background }, base: base)?["background"] == nil, "deleted")
        // An old file may hold two of a kind: only the first, which Auto rewrites, counts.
        var two = fresh.localEdits
        two.append(two[i])
        two[two.count - 1].adjustments.exposure += 5
        #expect(Taste.localOffsets(kept: two, base: base)?["background"]?.exposure == 0)
    }

    @Test func filesFromBeforeStillOpen() throws {
        let old = #"{"samples":[{"photo":"a","features":[0.7],"offset":{"exposure":0.3,"contrast":0,"highlights":0,"shadows":0,"whites":0,"blacks":0,"temperature":0,"tint":0,"saturation":0,"vibrance":0,"shadowGrade":{"hue":0,"saturation":0,"luminance":0},"midtoneGrade":{"hue":0,"saturation":0,"luminance":0},"highlightGrade":{"hue":0,"saturation":0,"luminance":0},"clarity":0,"sharpening":0}}]}"#
        let taste = try JSONDecoder().decode(Taste.self, from: Data(old.utf8))
        #expect(taste.samples.first?.local == nil && taste.samples.first?.offset.exposure == 0.3)
    }
}

/// Learning and nudging Auto's local edits in the editor.
@MainActor
struct LocalTasteEditorTests {
    private let portrait = AutoFacts(middle: -2, hasPerson: true, subjects: 1, subjectShare: 0.2, subjectDepth: 0.5, focus: CGPoint(x: 0.4, y: 0.6))
    private func background(_ s: EditDocumentState) -> LocalEdit? { s.localEdits.first { $0.mask == .background && $0.isAuto == true } }

    @Test func aSofterBackgroundIsLearnedAndNudgedOnTheNextPhoto() async throws {
        let editor = Editor(), edits = Fixtures.folder.appending(path: UUID().uuidString)
        await editor.load(Fixtures.jpeg, editsFolder: edits)
        editor.applyAuto(portrait)
        let plain = try #require(background(editor.state)), id = plain.id
        editor.change("Exposure") { $0[edit: id].adjustments.exposure += 0.45 }
        #expect(abs((editor.taste.taste.samples.first?.local?["background"]?.exposure ?? 0) - 0.45) < 1e-9)

        await editor.load(Fixtures.heif, editsFolder: edits)
        editor.applyAuto(portrait)
        let nudged = try #require(background(editor.state))
        #expect(abs(nudged.adjustments.exposure - plain.adjustments.exposure - 0.15) < 1e-9, "one photo moves a third of the way")
        let once = editor.state
        editor.applyAuto(portrait)
        #expect(editor.state == once, "twice is the same as once")
        // Keeping the nudge counts as what the first photo said.
        #expect(abs((editor.taste.taste.samples.last?.local?["background"]?.exposure ?? 0) - 0.45) < 1e-9)
    }
}

/// Real photos and a made-up person who likes Auto's backgrounds lighter and its skies less cool.
@Suite(.serialized)
struct LocalTasteRealPhotoTests {
    @Test(.enabled(if: Fixtures.real.count >= 8, "needs the test photos"))
    func learnsEachEditOnItsOwnKindOfPhoto() async throws {
        var facts: [(String, AutoFacts)] = []
        for url in Fixtures.real { facts.append((url.lastPathComponent, await AutoFacts.look(at: try Photo(url: url)))) }
        let split = facts.count * 6 / 11
        var taste = Taste()
        for (i, (_, f)) in facts.prefix(split).enumerated() {
            let edits = Taste.autoEdits(AutoEdit.plan(f, for: EditDocumentState()))
            var local: [String: LayerAdjustment] = [:]
            if edits["background"] != nil { local["background"] = LayerAdjustment(exposure: 0.3) }
            if edits["sky"] != nil { local["sky"] = LayerAdjustment(temperature: 6) }
            taste.keep(Taste.Sample(photo: "\(i)", features: Taste.features(f), offset: LayerAdjustment(), local: local))
        }
        var nudged = 0
        for (name, f) in facts.dropFirst(split) {
            let e = taste.estimate(for: f, photo: "new"), edits = Taste.autoEdits(AutoEdit.plan(f, for: EditDocumentState()))
            print("value local taste \(name): \(AutoEdit.kind(f)) edits \(edits.keys.sorted()) → background \(e.localNudge["background"]?.exposure ?? 0) sky \(e.localNudge["sky"]?.temperature ?? 0)")
            // Each nudge only ever says what was learned, on photos of a kind that had it.
            #expect((e.localNudge["background"]?.exposure ?? 0) <= 0.3 && (e.localNudge["sky"]?.temperature ?? 0) <= 6)
            #expect(e.localNudge["background"]?.temperature ?? 0 == 0 && e.localNudge["sky"]?.exposure ?? 0 == 0)
            if edits.keys.contains(where: { e.localNudge[$0] != nil }) { nudged += 1 }
        }
        print("value local taste nudged \(nudged) of \(facts.count - split)")
        #expect(nudged > 0)
    }
}
