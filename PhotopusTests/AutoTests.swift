import CoreImage
import Foundation
import Testing
@testable import Photopus

/// The rules, without any photo.
struct AutoRuleTests {
    /// Someone standing in front of a sharp, distant background, in good light.
    private let person = AutoFacts(hasPerson: true, subjects: 1, subjectShare: 0.2, subjectDepth: 0.5, focus: CGPoint(x: 0.4, y: 0.6))

    private func with(_ facts: AutoFacts, _ change: (inout AutoFacts) -> Void) -> AutoFacts { var f = facts; change(&f); return f }
    private func plan(_ facts: AutoFacts, _ state: EditDocumentState = .init()) -> EditDocumentState { AutoEdit.plan(facts, for: state) }

    @Test func kinds() {
        #expect(AutoEdit.kind(person) == .portrait)
        #expect(AutoEdit.kind(with(person) { $0.hasPerson = false }) == .subject)
        #expect(AutoEdit.kind(with(person) { $0.subjectShare = 0.02 }) == .other)
        #expect(AutoEdit.kind(with(person) { $0.subjectShare = 0.021 }) == .portrait)
        #expect(AutoEdit.kind(with(person) { $0.subjects = 0 }) == .other)
    }

    @Test func aGoodPhotoWithoutASubjectStaysAsItIs() {
        #expect(plan(AutoFacts()) == EditDocumentState())
        #expect(plan(AutoFacts(dark: -3.2, middle: -1, bright: 1.6)) == EditDocumentState())
        #expect(plan(AutoFacts(middle: 1.2)) == EditDocumentState())
    }

    @Test func light() {
        #expect(abs(plan(AutoFacts(middle: -2)).globalAdjustments.exposure - 0.5) < 1e-9)
        #expect(abs(plan(AutoFacts(middle: 1.6)).globalAdjustments.exposure + 0.2) < 1e-9)
        #expect(plan(AutoFacts(middle: -9)).globalAdjustments.exposure == 0.7)
        #expect(plan(AutoFacts(middle: 9)).globalAdjustments.exposure == -0.5)
        #expect(plan(AutoFacts(bright: 1.7)).globalAdjustments.highlights < 0)
        #expect(plan(AutoFacts(dark: -3.3)).globalAdjustments.shadows > 0)
    }

    @Test func aPortrait() throws {
        let s = plan(person)
        #expect(s.localEdits.map(\.mask) == [.background, .subject])
        #expect(s.lensBlur.enabled && s.lensBlur.focusPoint == person.focus && s.vignette.enabled)
        #expect(s.localEdits.allSatisfy { $0.adjustments.clarity == 0 })
        #expect(plan(with(person) { $0.hasPerson = false }).localEdits.last?.adjustments.clarity == 15)
        // Lifted more in front of a bright background, and never darkened.
        func lift(_ light: Double) -> Double { plan(with(person) { $0.subjectLight = light }).localEdits[1].adjustments.exposure }
        #expect(lift(-3) == 0.35 && lift(-0.2) > lift(0.2) && lift(2) == 0)
    }

    @Test func blursOnlyWhereItHelps() {
        #expect(!plan(with(person) { $0.subjects = 2 }).lensBlur.enabled)
        #expect(!plan(with(person) { $0.backgroundDetail = 0.4 }).lensBlur.enabled)
        #expect(!plan(with(person) { $0.subjectDepth = 0 }).lensBlur.enabled)
        #expect(!plan(with(person) { $0.focus = nil }).lensBlur.enabled)
    }

    @Test func aSmallSubjectLeavesTheBackgroundMoreAlone() {
        let small = plan(with(person) { $0.subjectShare = 0.03 }), large = plan(person)
        #expect(small.localEdits[0].adjustments.exposure > large.localEdits[0].adjustments.exposure)
        #expect(small.vignette.intensity > large.vignette.intensity)
    }

    @Test func keepsWhatIsAlreadyThere() {
        var mine = EditDocumentState(globalAdjustments: .init(exposure: 0.1, highlights: 5, shadows: -5))
        mine.localEdits = [LocalEdit(name: "Face", mask: .subject, adjustments: .strong)]
        mine.vignette.intensity = 20 // set, but switched off
        mine.lensBlur.falloff = 10
        let s = plan(with(person) { ($0.dark, $0.middle, $0.bright) = (-6, -4, 3) }, mine)
        #expect(s.globalAdjustments == mine.globalAdjustments && s.vignette == mine.vignette && s.lensBlur == mine.lensBlur)
        #expect(s.localEdits.first == mine.localEdits.first && s.localEdits.map(\.mask) == [.subject, .background])
    }

    @Test(arguments: [0, 1e300, -1e300, .infinity, -.infinity, .nan] as [Double]) func anyNumbersGiveValidEdits(_ v: Double) {
        for hasPerson in [true, false] {
            for share in [v, 0.5] {
                let s = plan(AutoFacts(dark: v, middle: v, bright: v, hasPerson: hasPerson, subjects: 1, subjectShare: share, subjectLight: v, subjectDepth: v,
                                       backgroundDetail: v, focus: CGPoint(x: 0.5, y: 0.5)))
                #expect(s == s.checked)
            }
        }
    }
}

/// These look at pictures.
@Suite(.serialized)
struct AutoLookTests {
    @Test func aPlainPhoto() async throws {
        let url = Fixtures.folder.appending(path: "auto-\(UUID()).jpg")
        try Renderer.shared.export.writeJPEGRepresentation(of: Fixtures.color(0.18, 0.18, 0.18).cropped(to: CGRect(x: 0, y: 0, width: 800, height: 600)), to: url, colorSpace: Renderer.displayP3)
        let facts = await AutoFacts.look(at: try Photo(url: url))
        #expect(facts.subjects == 0 && !facts.hasPerson && abs(facts.middle) < 0.05 && abs(facts.dark) < 0.05 && abs(facts.bright) < 0.05)
    }

    /// Real photos. With PHOTOPUS_AUTO_PAIRS set to a folder, also writes before and after there, to judge by eye.
    @Test func realPhotos() async throws {
        let pairs = ProcessInfo.processInfo.environment["PHOTOPUS_AUTO_PAIRS"].map { URL(filePath: $0) }
        for url in Fixtures.real {
            let photo = try Photo(url: url), t = ContinuousClock.now
            let f = await AutoFacts.look(at: photo), time = (ContinuousClock.now - t) / .milliseconds(1)
            let s = AutoEdit.plan(f, for: EditDocumentState())
            func short(_ v: Double) -> String { v.formatted(.number.precision(.fractionLength(2))) }
            print("value auto \(url.lastPathComponent): \(AutoEdit.kind(f)), \(Int(time)) ms, light \(short(f.dark)) \(short(f.middle)) \(short(f.bright)), subjects \(f.subjects) share \(short(f.subjectShare)) light \(short(f.subjectLight)) depth \(short(f.subjectDepth)) detail \(short(f.backgroundDetail)), blur \(s.lensBlur.enabled)")
            #expect(s == s.checked)
            guard let pairs else { continue }
            let before = photo.proxy(for: .init()).image, after = Renderer.shared.finished(photo, s, size: .preview, headroom: 1)
            let both = after.transformed(by: .init(translationX: before.extent.width + 20, y: 0)).composited(over: before)
            let white = Fixtures.color(1, 1, 1).cropped(to: both.extent)
            try Renderer.shared.export.writeJPEGRepresentation(of: both.composited(over: white), to: pairs.appending(path: url.deletingPathExtension().lastPathComponent + ".jpg"), colorSpace: Renderer.displayP3)
        }
    }
}
