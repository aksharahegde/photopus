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
        // Stronger than for a thing, but with more of the background's colour kept.
        let thing = plan(with(person) { $0.hasPerson = false }), (mine, its) = (s.localEdits[0].adjustments, thing.localEdits[0].adjustments)
        #expect(mine.exposure < its.exposure && mine.saturation > its.saturation && s.vignette.intensity < thing.vignette.intensity)
        // Lifted more in front of a bright background, and always a little.
        func lift(_ light: Double) -> Double { plan(with(person) { $0.subjectLight = light }).localEdits[1].adjustments.exposure }
        #expect(lift(-3) == 0.3 && lift(0) > lift(0.1) && lift(2) == 0.1)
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

    /// A studio wall or a white sky.
    @Test func aBrightBackgroundIsNotDarkened() {
        let pale = with(person) { ($0.middle, $0.bright, $0.backgroundLight) = (1.9, 2.3, 1.8) }, s = plan(pale)
        #expect(s.localEdits.map(\.mask) == [.subject] && !s.vignette.enabled && s.globalAdjustments == LayerAdjustment())
        // Less and less on the way there.
        func background(_ light: Double) -> Double { plan(with(person) { $0.backgroundLight = light }).localEdits[0].adjustments.exposure }
        #expect(background(1) == background(-3) && background(1) < background(1.4) && background(1.4) < background(1.7))
        // Without a subject, or with one in a landscape, a photo that is too bright still gets darker.
        #expect(plan(AutoFacts(middle: 1.9)).globalAdjustments.exposure < 0)
        #expect(plan(with(pale) { ($0.hasPerson, $0.sky) = (false, 0.5) }).globalAdjustments.exposure < 0)
    }

    /// Hills under a blue sky, with a lake.
    private let view = AutoFacts(sky: 0.4, water: 0.3, nature: 0.3, skyBlue: 0.6, skyLight: 1)

    @Test func landscapeKinds() {
        #expect(AutoEdit.kind(view) == .landscape)
        #expect(AutoEdit.kind(AutoFacts(sky: 0.1)) == .other && AutoEdit.kind(AutoFacts(sky: 0.11)) == .landscape && AutoEdit.kind(AutoFacts(sky: 0.06, water: 0.06)) == .landscape)
        #expect(AutoEdit.kind(AutoFacts(nature: 0.5)) == .other && AutoEdit.kind(AutoFacts(nature: 0.51)) == .landscape)
        // A boat is part of the view, a person is not.
        let boat = with(view) { ($0.subjects, $0.subjectShare) = (1, 0.1) }
        #expect(AutoEdit.kind(boat) == .landscape && AutoEdit.kind(with(boat) { $0.hasPerson = true }) == .portrait)
        #expect(AutoEdit.kind(with(boat) { ($0.sky, $0.water) = (0.34, 0) }) == .subject)
    }

    @Test func threeTones() {
        #expect(plan(view).localEdits.map(\.mask) == [.sky, .water, .land] && plan(view).vignette.enabled && !plan(view).lensBlur.enabled)
        #expect(plan(with(view) { $0.water = 0.04 }).localEdits.map(\.mask) == [.sky, .land])
        #expect(plan(with(view) { $0.sky = 0 }).localEdits.map(\.mask) == [.water, .land])
        #expect(plan(with(view) { ($0.sky, $0.water) = (0.5, 0.48) }).localEdits.map(\.mask) == [.sky, .water])
    }

    @Test func skies() {
        func sky(_ blue: Double, _ light: Double = 1) -> LayerAdjustment? { plan(with(view) { ($0.skyBlue, $0.skyLight) = (blue, light) }).localEdits.first { $0.mask == .sky }?.adjustments }
        #expect(sky(0.16)!.vibrance > 0 && sky(0.16)!.temperature == 0)
        #expect(sky(0)!.contrast > sky(0.16)!.contrast && sky(0)!.vibrance == 0 && sky(-0.15) == sky(0.15))
        #expect(sky(0.6, -3) == nil)
        // A sunset gets warmer, and nothing in the photo bluer.
        #expect(sky(-0.16)!.temperature > 0)
        let sunset = plan(with(view) { $0.skyBlue = -0.5 })
        #expect(sunset.localEdits.count == 3 && sunset.localEdits.allSatisfy { $0.adjustments.shadowGrade == ToneGrade() && $0.adjustments.temperature >= 0 })
    }

    /// Land holds the people in a landscape, and skin pushed towards orange is the first thing people notice.
    @Test func lessColourOnSkin() {
        func land(_ f: AutoFacts) -> LayerAdjustment { plan(f).localEdits.first { $0.mask == .land }!.adjustments }
        let alone = land(view), mine = land(with(view) { $0.hasPerson = true })
        #expect(mine.temperature > 0 && mine.temperature < alone.temperature && mine.highlightGrade.saturation < alone.highlightGrade.saturation)
        let forest = plan(AutoFacts(hasPerson: true, nature: 0.9)).globalAdjustments
        #expect(forest.shadowGrade.saturation < plan(AutoFacts(nature: 0.9)).globalAdjustments.shadowGrade.saturation)
    }

    @Test func twoTonesWithoutSkyOrWater() {
        let forest = AutoFacts(nature: 0.9), s = plan(forest)
        #expect(s.localEdits.isEmpty && s.globalAdjustments.shadowGrade.hue > 0.5 && s.globalAdjustments.highlightGrade.hue < 0.2)
        #expect(plan(forest, s) == s)
        let mine = EditDocumentState(globalAdjustments: .init(vibrance: -5, shadowGrade: .init(hue: 0.9, saturation: 0.4)))
        let kept = plan(forest, mine).globalAdjustments
        #expect(kept.vibrance == -5 && kept.shadowGrade == mine.globalAdjustments.shadowGrade && kept.clarity > 0)
    }

    /// Before Auto knew landscapes, it saw a subject in photos of boats.
    @Test func editsForAnotherKindOfPhotoGoAway() {
        var old = plan(with(person) { $0.hasPerson = false })
        old.localEdits.append(LocalEdit(name: "Mine", mask: .subject, adjustments: .strong))
        #expect(plan(view, old).localEdits.map(\.mask) == [.subject, .sky, .water, .land] && plan(view, old).localEdits[0].name == "Mine")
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
                let s = plan(AutoFacts(dark: v, middle: v, bright: v, hasPerson: hasPerson, subjects: 1, subjectShare: share, subjectLight: v, backgroundLight: v, subjectDepth: v,
                                       backgroundDetail: v, focus: CGPoint(x: 0.5, y: 0.5)))
                #expect(s == s.checked)
                let view = plan(AutoFacts(sky: share, water: v, nature: v, skyBlue: v, skyLight: v))
                #expect(view == view.checked)
            }
        }
    }
}

@MainActor
struct AutoButtonTests {
    private let portrait = AutoFacts(middle: -2, hasPerson: true, subjects: 1, subjectShare: 0.2, subjectDepth: 0.5, focus: CGPoint(x: 0.4, y: 0.6))

    private func open(_ url: URL = Fixtures.jpeg) async -> (Editor, edits: URL) {
        let editor = Editor(), edits = Fixtures.folder.appending(path: UUID().uuidString)
        await editor.load(url, editsFolder: edits)
        return (editor, edits)
    }

    private func waitForAuto(_ editor: Editor) async throws {
        for _ in 0..<600 where editor.isFindingAuto { try await Task.sleep(for: .milliseconds(50)) }
        #expect(!editor.isFindingAuto)
    }

    @Test func isOneUndoStep() async throws {
        let (editor, edits) = await open()
        editor.change("Contrast") { $0.globalAdjustments.contrast = 10 }
        let before = editor.state
        editor.applyAuto(portrait)
        let after = editor.state
        #expect(after.localEdits.count == 2 && after.lensBlur.enabled && after.vignette.enabled && after.globalAdjustments.exposure > 0 && editor.selectedID == nil)
        #expect(editor.undoSteps.map(\.name) == ["Contrast", "Auto"])
        editor.undo()
        #expect(editor.state == before)
        editor.redo()
        #expect(editor.state == after)
        Sidecar.waitForSaves()
        let again = Editor()
        await again.load(Fixtures.jpeg, editsFolder: edits)
        #expect(again.state == after, "Auto's mark is saved too")
    }

    @Test func twiceIsTheSameAsOnce() async throws {
        let (editor, _) = await open()
        editor.applyAuto(portrait)
        let once = editor.state
        editor.applyAuto(portrait)
        #expect(editor.state == once && editor.undoSteps.count == 1 && editor.showsNothingToDo)
        // Its own edits go back to what Auto makes of them, and undo returns the change.
        let id = once.localEdits[0].id
        editor.change("Exposure") { $0[edit: id].adjustments.exposure = 2 }
        let mine = editor.state
        editor.applyAuto(portrait)
        #expect(editor.state == once)
        editor.undo()
        #expect(editor.state == mine)
        // A copy belongs to the user.
        editor.duplicateEdit(id)
        let copy = editor.state.localEdits[1]
        editor.applyAuto(portrait)
        #expect(editor.state.localEdits.contains(copy) && editor.state.localEdits.count == 3)
    }

    @Test func waitsForADragAndKeepsLaterEdits() async throws {
        let (editor, _) = await open(try darkPhoto())
        editor.auto()
        #expect(editor.isFindingAuto && !editor.canAuto)
        editor.update { $0.globalAdjustments.contrast = 25 }
        try await Task.sleep(for: .seconds(2))
        #expect(editor.isFindingAuto && editor.undoSteps.isEmpty, "the drag is not over")
        editor.commit("Contrast")
        try await waitForAuto(editor)
        #expect(editor.undoSteps.map(\.name) == ["Contrast", "Auto"] && editor.state.globalAdjustments.contrast == 25 && editor.state.globalAdjustments.exposure > 0)
    }

    @Test func anotherPhotoGetsNothing() async throws {
        let (editor, edits) = await open(try darkPhoto())
        editor.auto()
        await editor.load(Fixtures.heif, editsFolder: edits)
        try await waitForAuto(editor)
        #expect(!editor.isEdited && editor.undoSteps.isEmpty)
    }

    /// Closing a window lets go of its editor. Auto must neither save its result nor keep the editor, even halfway through a drag.
    @Test(arguments: [false, true]) func aClosedWindowGetsNothing(isDragging: Bool) async throws {
        var (editor, edits): (Editor?, URL) = await open(try darkPhoto())
        weak let closed = editor
        let photo = try #require(editor?.photo)
        if isDragging { editor?.update { $0.globalAdjustments.contrast = 25 } }
        editor?.auto()
        #expect(closed?.isFindingAuto == true)
        editor = nil
        _ = await AutoFacts.look(at: photo, crop: Crop())
        for _ in 0..<100 where closed != nil { try await Task.sleep(for: .milliseconds(50)) }
        try await Task.sleep(for: .milliseconds(300))
        Sidecar.waitForSaves()
        #expect(closed == nil)
        #expect(((try? FileManager.default.contentsOfDirectory(atPath: edits.path)) ?? []).isEmpty)
    }

    /// Next Photo replaces the editor, but an export may still hold the old one.
    @Test func thePhotoBeforeNextGetsNothing() async throws {
        let (editor, _) = await open(try darkPhoto())
        editor.auto()
        editor.close()
        try await waitForAuto(editor)
        #expect(!editor.isEdited && editor.undoSteps.isEmpty)
    }

    @Test func modelsAreFreedAfterARest() async throws {
        let model = BundledModel("DepthAnythingV2SmallF16", rest: .milliseconds(500)), picture = Fixtures.color(0.2, 0.3, 0.4).cropped(to: CGRect(x: 0, y: 0, width: 64, height: 64))
        #expect(!model.isLoaded)
        guard model.look(at: picture) != nil else { return } // not downloaded
        #expect(model.isLoaded)
        for _ in 0..<100 where model.isLoaded { try await Task.sleep(for: .milliseconds(50)) }
        #expect(!model.isLoaded)
        #expect(model.look(at: picture) != nil, "it loads again")
    }

    @Test func notInCrop() async throws {
        let (editor, _) = await open()
        editor.tab = .crop
        editor.auto()
        #expect(!editor.canAuto && !editor.isFindingAuto)
    }

    private func darkPhoto() throws -> URL {
        let url = Fixtures.folder.appending(path: "dark-\(UUID()).jpg")
        try Renderer.shared.export.writeJPEGRepresentation(of: Fixtures.color(0.02, 0.02, 0.02).cropped(to: CGRect(x: 0, y: 0, width: 800, height: 600)), to: url, colorSpace: Renderer.displayP3)
        return url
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

    /// Real photos. With PHOTOPUS_AUTO_PAIRS set to a folder, also writes before and after there, for `scripts/compare.sh`.
    @Test func realPhotos() async throws {
        let pairs = ProcessInfo.processInfo.environment["PHOTOPUS_AUTO_PAIRS"].map { URL(filePath: $0) }
        for url in Fixtures.real {
            let photo = try Photo(url: url), t = ContinuousClock.now
            let f = await AutoFacts.look(at: photo), time = (ContinuousClock.now - t) / .milliseconds(1)
            let s = AutoEdit.plan(f, for: EditDocumentState())
            func short(_ v: Double) -> String { v.formatted(.number.precision(.fractionLength(2))) }
            print("value auto \(url.lastPathComponent): \(AutoEdit.kind(f)), \(Int(time)) ms, light \(short(f.dark)) \(short(f.middle)) \(short(f.bright)), subjects \(f.subjects) share \(short(f.subjectShare)) light \(short(f.subjectLight)) background \(short(f.backgroundLight)) depth \(short(f.subjectDepth)) detail \(short(f.backgroundDetail)), sky \(short(f.sky)) blue \(short(f.skyBlue)) water \(short(f.water)) nature \(short(f.nature)), blur \(s.lensBlur.enabled), level \(f.level.map(short) ?? "none")")
            #expect(s == s.checked)
            guard let pairs else { continue }
            for (name, state) in [("before", EditDocumentState()), ("after", s)] {
                let file = pairs.appending(path: "\(url.deletingPathExtension().lastPathComponent).\(AutoEdit.kind(f)).\(name).jpg")
                // Without the photo's own metadata, because the pairs are sent to other people.
                let image = Renderer.shared.finished(photo, state, size: .preview, headroom: 1).settingProperties([:])
                try Renderer.shared.export.writeJPEGRepresentation(of: image, to: file, colorSpace: Renderer.displayP3)
            }
        }
    }
}
