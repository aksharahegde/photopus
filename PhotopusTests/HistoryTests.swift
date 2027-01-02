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

    @Test func goingToAnyMomentAndBack() async throws {
        let editor = try await open()
        var states = [editor.state]
        for i in 1...6 {
            editor.change("Step \(i)") { $0.globalAdjustments.contrast = Double(i); if i == 4 { $0.crop.rotationDegrees = 2 } }
            states.append(editor.state)
        }
        for end in [2, 5, 0, 6, 3] {
            editor.go(toStep: end)
            #expect(editor.state == states[end] && editor.undoSteps.count == end && editor.redoSteps.count == 6 - end)
            #expect((0...6).map { editor.state(afterStep: $0) } == states, "the others can still be reached")
            #expect(editor.historyRows.map(\.end) == [6, 5, 4, 3, 2, 1, 0])
        }
        editor.go(toStep: 7)
        editor.go(toStep: -1)
        #expect(editor.undoSteps.count == 3, "there is nothing there")
        editor.undo()
        editor.redo()
        #expect(editor.state == states[3])

        // Pointing at a moment shows it and changes nothing.
        editor.split = 0.5
        editor.previewedStep = 5
        #expect(editor.visibleState == states[5] && editor.state == states[3] && editor.undoSteps.count == 3 && editor.drawnSplit == nil)
        editor.viewport = Viewport(zoom: 2)
        #expect(editor.visibleState.globalAdjustments.contrast == 5 && editor.visibleState.crop == states[3].crop, "zoomed in, the photo stays where it is")
        editor.change("New") { $0.globalAdjustments.tint = 9 }
        #expect(editor.previewedStep == nil && editor.visibleState == editor.state)
        #expect(editor.historyRows.map(\.title) == ["New", "Step 3", "Step 2", "Step 1", "When Opened"], "a new change ends the undone ones")

        // Not during a drag.
        editor.update { $0.globalAdjustments.tint = 20 }
        editor.go(toStep: 0)
        #expect(editor.undoSteps.count == 4)
    }

    @Test func repeatsShareARow() async throws {
        let editor = try await open()
        func rows() -> [String] { editor.historyRows.map { [$0.title, $0.detail].compactMap(\.self).joined(separator: " | ") } }
        for value in [0.2, 0.5, 0.85] { editor.change("Exposure") { $0.globalAdjustments.exposure = value } }
        editor.addEdit(.newLinear)
        let id = try #require(editor.selectedID)
        editor.change("Exposure") { $0[adjustments: id].exposure = -1 }
        editor.change("Exposure") { $0.globalAdjustments.exposure = 1 }
        #expect(rows() == ["Exposure | +0.85 → +1.00", "Exposure | Linear Gradient, 0.00 → -1.00", "Add Linear Gradient", "Exposure ×3 | 0.00 → +0.85", "When Opened"])

        // Now is always a row, also halfway through repeats.
        editor.go(toStep: 2)
        #expect(Array(rows().suffix(3)) == ["Exposure | +0.50 → +0.85", "Exposure ×2 | 0.00 → +0.50", "When Opened"])
        #expect(editor.historyRows.contains { $0.end == 2 })
        editor.go(toStep: 6)

        // Presets tried one after another, with their Amount.
        editor.choosePreset(try #require(Preset.named("Vivid")))
        editor.setPresetAmount(0.6, isDone: true)
        #expect(rows().first == "Preset Vivid | Amount 60%")
        editor.choosePreset(try #require(Preset.named("Dramatic")))
        #expect(rows().first == "Preset Dramatic" && editor.historyRows.count == 6)

        // Auto with its Amount.
        editor.change(Editor.autoName) { $0.globalAdjustments.contrast = 40; $0.globalAdjustments.shadows = 10 }
        editor.setAutoAmount(0.5, isDone: true)
        editor.setAutoAmount(0.3, isDone: true)
        #expect(rows().first == "Auto | Amount 30%" && editor.historyRows.count == 7)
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
