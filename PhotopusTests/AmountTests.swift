import CoreGraphics
import Foundation
import Testing
@testable import Photopus

/// `AutoEdit.blend`, without any photo.
struct AutoAmountTests {
    private let portrait = AutoFacts(middle: -2, hasPerson: true, subjects: 1, subjectShare: 0.2, subjectDepth: 0.5, focus: CGPoint(x: 0.4, y: 0.6))
    private var before: EditDocumentState {
        var s = EditDocumentState()
        s.source = SourceInfo(fingerprint: "x", width: 4000, height: 3000)
        s.globalAdjustments.contrast = 20
        s.crop.rotationDegrees = 0
        return s
    }

    @Test func noneIsBeforeAndAllIsAuto() {
        var full = AutoEdit.plan(portrait, for: before)
        full.crop.rotationDegrees = 2
        #expect(AutoEdit.blend(before, full, amount: 1) == full)
        let none = AutoEdit.blend(before, full, amount: 0)
        #expect(none.globalAdjustments == before.globalAdjustments && none.crop.rotationDegrees == 2, "straightening stays")
        #expect(none.localEdits.allSatisfy { $0.opacity == 0 } && !none.localEdits.isEmpty)
        #expect(none.lensBlur.intensity == 0 || !full.lensBlur.enabled)
    }

    @Test func halfIsHalfway() {
        let full = AutoEdit.plan(portrait, for: before), half = AutoEdit.blend(before, full, amount: 0.5)
        let a = before.globalAdjustments, b = full.globalAdjustments, m = half.globalAdjustments
        #expect(b.exposure > 0 && abs(m.exposure - b.exposure / 2) < 1e-9)
        #expect(m.contrast == a.contrast + (b.contrast - a.contrast) / 2)
        #expect(half.localEdits.allSatisfy { $0.opacity == 0.5 })
        if full.vignette.enabled { #expect(abs(half.vignette.intensity - full.vignette.intensity / 2) < 1e-9) }
    }

    /// An edit an earlier Auto made is changed by this one, so it moves between the two rather than fading.
    @Test func editsAutoHadMadeBeforeMoveBetween() throws {
        let first = AutoEdit.plan(portrait, for: before)
        let darker = AutoFacts(middle: -3, hasPerson: true, subjects: 1, subjectShare: 0.4, subjectDepth: 0.5, focus: CGPoint(x: 0.4, y: 0.6))
        let full = AutoEdit.plan(darker, for: first), half = AutoEdit.blend(first, full, amount: 0.5)
        for edit in half.localEdits {
            let old = try #require(first.localEdits.first { $0.id == edit.id }), new = try #require(full.localEdits.first { $0.id == edit.id })
            #expect(edit.opacity == 1 && abs(edit.adjustments.exposure - (old.adjustments.exposure + new.adjustments.exposure) / 2) < 1e-9)
        }
    }

    /// At none, everything Auto touched is as it was: edits it removed or rebuilt, and the effects.
    @Test func noneGivesBackWhatAutoRemovedOrRebuilt() {
        var start = AutoEdit.plan(portrait, for: before)
        start.localEdits[0].opacity = 0.5
        start.localEdits[0].isEnabled = false
        start.localEdits.append(LocalEdit(name: "Sky", mask: .sky, adjustments: LayerAdjustment(exposure: -0.3), isAuto: true))
        let full = AutoEdit.plan(portrait, for: start)
        #expect(!full.localEdits.contains { $0.mask == .sky } && full.localEdits[0].opacity == 1, "Auto removed and rebuilt them")
        let none = AutoEdit.blend(start, full, amount: 0)
        #expect(none.localEdits.filter { $0.isAuto == true } == start.localEdits.filter { $0.isAuto == true })
        #expect(none.vignette == start.vignette && none.lensBlur == start.lensBlur)
        let half = AutoEdit.blend(start, full, amount: 0.5)
        #expect(half.localEdits.first { $0.mask == .sky }?.opacity == 0.5 && half.localEdits[0].opacity == 0.75)
    }

    @Test func amountsOutsideTheRangeAreTheEnds() {
        let full = AutoEdit.plan(portrait, for: before)
        #expect(AutoEdit.blend(before, full, amount: 2) == full && AutoEdit.blend(before, full, amount: .nan) == full)
        #expect(AutoEdit.blend(before, full, amount: -1) == AutoEdit.blend(before, full, amount: 0))
    }
}

/// The Amount slider in the editor.
@MainActor
struct AutoAmountEditorTests {
    private let portrait = AutoFacts(middle: -2, hasPerson: true, subjects: 1, subjectShare: 0.2, subjectDepth: 0.5, focus: CGPoint(x: 0.4, y: 0.6))

    @Test func amountIsAnUndoStepAndGoesAfterAnotherChange() async throws {
        let editor = Editor()
        await editor.load(Fixtures.jpeg, editsFolder: Fixtures.folder.appending(path: UUID().uuidString))
        #expect(editor.autoAmount == nil)
        let start = editor.state
        editor.applyAuto(portrait)
        let full = editor.state
        #expect(editor.autoAmount == 1)

        editor.setAutoAmount(0.3, isDone: false)
        #expect(editor.autoAmount == 0.3 && editor.undoSteps.count == 1, "live while dragging")
        editor.setAutoAmount(0.4, isDone: true)
        #expect(editor.autoAmount == 0.4 && editor.undoSteps.last?.name == Editor.autoAmountName)
        #expect(editor.state == AutoEdit.blend(start, full, amount: 0.4))
        editor.setAutoAmount(0, isDone: true)
        #expect(editor.state.globalAdjustments == start.globalAdjustments)

        editor.undo()
        #expect(editor.autoAmount == 0.4)
        editor.undo()
        #expect(editor.autoAmount == 1 && editor.state == full, "Undo goes back to the whole of Auto")
        editor.redo()

        // Arrow keys and VoiceOver make whole steps; a drag cut short by another change leaves nothing behind.
        editor.setAutoAmount(0.3, isDone: false)
        editor.revert()
        #expect(editor.autoAmount == nil)
        // Like any slider's, the cut-short drag became a step of its own under the next change's name.
        editor.undo(); editor.undo()
        #expect(editor.autoAmount == 0.4 && editor.state == AutoEdit.blend(start, full, amount: 0.4), "and its 30% is not left showing")

        editor.change("Shadows") { $0.globalAdjustments.shadows = 5 }
        #expect(editor.autoAmount == nil)
        editor.setAutoAmount(0.1, isDone: true)
        #expect(editor.state.globalAdjustments.shadows == 5, "nothing to blend any more")
    }

    /// Taste learns what you keep: half of Auto teaches Auto to do less.
    @Test func tasteLearnsTheAmount() async throws {
        let editor = Editor()
        await editor.load(Fixtures.jpeg, editsFolder: Fixtures.folder.appending(path: UUID().uuidString))
        editor.applyAuto(portrait)
        let full = editor.state.globalAdjustments
        editor.setAutoAmount(0.5, isDone: true)
        let learned = try #require(editor.taste.taste.samples.first)
        #expect(full.exposure > 0 && abs(learned.offset.exposure + full.exposure / 2) < 1e-9)
    }
}
