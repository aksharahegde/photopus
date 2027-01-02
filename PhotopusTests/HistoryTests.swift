import Foundation
import Testing
@testable import Photopus

/// Phase 44: what the badge says after Undo and Redo, and history that lasts until you quit.
@MainActor @Suite(.serialized)
struct HistoryTests {
    private func open() async throws -> Editor {
        let folder = Fixtures.folder.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: "scene.jpg")
        try FileManager.default.copyItem(at: Fixtures.jpeg, to: url)
        return await reopen(url)
    }

    private func reopen(_ url: URL) async -> Editor {
        Sidecar.waitForSaves()
        let editor = Editor()
        await editor.load(url, editsFolder: url.deletingLastPathComponent())
        return editor
    }

    @Test func theBadgeSaysWhatChanged() async throws {
        let editor = try await open()
        func check(_ name: String, _ undid: String, _ redid: String, _ body: (inout EditDocumentState) -> Void) {
            editor.change(name, body)
            editor.undo()
            #expect(editor.note == "Undid " + undid)
            editor.redo()
            #expect(editor.note == "Redid " + redid)
        }
        check("Exposure", "Exposure, +0.40 → 0.00", "Exposure, 0.00 → +0.40") { $0.globalAdjustments.exposure = 0.4 }
        check("Sharpening", "Sharpening, 20 → 0", "Sharpening, 0 → 20") { $0.globalAdjustments.sharpening = 20 }
        check("Two", "Two", "Two") { ($0.globalAdjustments.contrast, $0.globalAdjustments.tint) = (5, 5) }

        editor.addEdit(.newLinear)
        let id = try #require(editor.selectedID)
        check("Contrast", "Contrast · Linear Gradient, -7 → 0", "Contrast · Linear Gradient, 0 → -7") { $0[adjustments: id].contrast = -7 }
        for percent in [7.0, 29, 57] { // these don't survive × 100 ÷ 100 exactly
            let old = NumberField.format(editor.state[edit: id].featherPercent, 0, signed: false), new = NumberField.format(percent, 0, signed: false)
            check("Feather", "Feather · Linear Gradient, \(new) → \(old)", "Feather · Linear Gradient, \(old) → \(new)") { $0[edit: id].featherPercent = percent }
        }
        check("Reset Linear Gradient", "Reset Linear Gradient, 0 → -7", "Reset Linear Gradient, -7 → 0") { $0[adjustments: id] = LayerAdjustment() }
        check("Delete Edit", "Delete Edit · Linear Gradient", "Delete Edit · Linear Gradient") { $0.localEdits = [] }

        check("Strength", "Strength · Vignette, -30 → 0", "Strength · Vignette, 0 → -30") { $0.vignette.intensity = -30 }
        check("Turn On Lens Blur", "Turn On Lens Blur", "Turn On Lens Blur") { $0.lensBlur.enabled = true }
        check("Straighten", "Straighten, +2.5° → 0.0°", "Straighten, 0.0° → +2.5°") {
            $0.crop = Crop(normalizedRect: CGRect(x: 0.1, y: 0.1, width: 0.8, height: 0.8), rotationDegrees: 2.5)
        }
        editor.undo()
        while !editor.undoSteps.isEmpty { editor.undo() }
        editor.note = nil
        editor.undo()
        #expect(editor.note == nil, "nothing was undone")
    }

    @Test func historyComesBackWithThePhoto() async throws {
        let first = try await open(), url = try #require(first.url)
        first.change("Exposure") { $0.globalAdjustments.exposure = 1 }
        first.change("Contrast") { $0.globalAdjustments.contrast = 10 }
        first.change("Straighten") { $0.crop = Crop(normalizedRect: CGRect(x: 0.1, y: 0.1, width: 0.8, height: 0.8), rotationDegrees: 2.5) }
        first.undo()
        first.close()

        let second = await reopen(url)
        #expect(second.state == first.state && second.undoSteps.map(\.name) == ["Exposure", "Contrast"] && second.redoSteps.map(\.name) == ["Straighten"])
        second.redo()
        #expect(second.state.crop.rotationDegrees == 2.5)
        for _ in 0..<3 { second.undo() }
        #expect(second.state.globalAdjustments == LayerAdjustment() && !second.isEdited)
        second.close()

        // All undone is still history: redo works.
        let third = await reopen(url)
        #expect(third.undoSteps.isEmpty && third.redoSteps.count == 3)
    }

    /// Edits that changed elsewhere are not the ones the steps lead to.
    @Test func historyOfOtherEditsStaysAway() async throws {
        let first = try await open(), url = try #require(first.url)
        first.change("Exposure") { $0.globalAdjustments.exposure = 1 }
        Sidecar.waitForSaves()
        let folder = url.deletingLastPathComponent()
        let file = try #require(FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).first { $0.pathExtension == "photopus" })
        var saved = try JSONDecoder().decode(EditDocumentState.self, from: Data(contentsOf: file))
        saved.globalAdjustments.exposure = 2
        try JSONEncoder().encode(saved).write(to: file)
        let second = await reopen(url)
        #expect(second.state.globalAdjustments.exposure == 2 && second.undoSteps.isEmpty && second.redoSteps.isEmpty)

        // Nor another photo's, even with the same contents.
        let other = try await open()
        #expect(other.undoSteps.isEmpty)
    }
}
