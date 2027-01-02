import AppKit
import SwiftUI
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

    /// One change taken out of the middle, for each part of the edits. The later changes stay.
    @Test func removingKeepsLaterChanges() throws {
        typealias Change = (inout EditDocumentState) -> Void
        let linear = LocalEdit(name: "Linear", mask: .newLinear), sky = LocalEdit(name: "Sky", mask: .sky, isAuto: true), brush = LocalEdit(name: "Brush", mask: .brush(strokes: [stroke(0)]))
        var start = EditDocumentState()
        start.localEdits = [linear, sky, brush]
        func check(_ name: String, _ change: Change, later: Change, line: Int = #line) {
            var after = start
            change(&after)
            var now = after
            later(&now)
            var expected = start
            later(&expected)
            #expect(now.removing(from: start, to: after) == expected, "\(name), line \(line)")
            #expect(after.removing(from: start, to: after) == start, "\(name) as the last change, line \(line)")
        }
        let another: Change = { $0.globalAdjustments.tint = 7; $0[adjustments: linear.id].blacks = 3; $0.vignette.radius = 20 }
        check("slider", { $0.globalAdjustments.exposure = 1 }, later: another)
        check("noise", { $0.globalAdjustments.noiseReduction = 20 }, later: another)
        check("wheel", { $0.globalAdjustments.shadowGrade = ToneGrade(hue: 0.5, saturation: 0.5) }, later: another)
        check("crop", { $0.crop.rotationDegrees = 3 }, later: another)
        check("range", { $0.dynamicRange = .hdr }, later: another)
        check("blur", { $0.lensBlur.enabled = true }, later: { $0.lensBlur.falloff = 10 })
        check("blur shape", { $0.lensBlur.mode = .linear; $0.lensBlur.manualGeometry = .newLinear }, later: { $0.lensBlur.intensity = 10 })
        check("style", { $0.monochrome.choose(.noir) }, later: { $0.monochrome.enabled = true })
        check("vignette", { $0.vignette.enabled = true; $0.vignette.intensity = -30 }, later: another)
        check("local slider", { $0[adjustments: linear.id].contrast = 5 }, later: another)
        check("name, switch and opacity", { $0.localEdits[0].name = "New"; $0.localEdits[0].isEnabled = false; $0.localEdits[0].opacity = 0.5 }, later: another)
        check("mask", { $0.localEdits[1].mask = .water }, later: another)
        check("add", { $0.localEdits.insert(LocalEdit(name: "Added", mask: .subject), at: 1) }, later: another)
        check("delete", { $0.localEdits.remove(at: 1) }, later: another)
        check("delete all", { $0.localEdits = [] }, later: { $0.globalAdjustments.tint = 7 })
        check("move", { $0.localEdits.swapAt(0, 2) }, later: another)
        check("replace", { $0.localEdits = [LocalEdit(name: "Pasted", mask: .subject)] }, later: { $0.localEdits.append(brush2) })
        check("stroke", { $0.localEdits[2].mask.add(stroke(1)) }, later: { $0.localEdits[2].mask.add(stroke(2)) })
    }

    private let brush2 = LocalEdit(name: "Later", mask: .newBrush)
    private func stroke(_ x: Double) -> BrushStroke { BrushStroke(points: [CGPoint(x: x / 10, y: 0.5)], size: 0.1, hardness: 0.5, opacity: 1) }

    @Test func whatChangedAgainStays() throws {
        let start = EditDocumentState()
        var after = start
        (after.globalAdjustments.exposure, after.globalAdjustments.contrast) = (0.5, 10)
        (after.lensBlur.mode, after.lensBlur.manualGeometry) = (.radial, .newRadial)
        after.localEdits = [LocalEdit(name: "Sky", mask: .sky), LocalEdit(name: "Water", mask: .water)]
        var now = after
        now.globalAdjustments.exposure = 0.8
        now.lensBlur.manualGeometry = .newLinear
        now.localEdits[0].adjustments.tint = 4
        let left = now.removing(from: start, to: after)
        #expect(left.globalAdjustments.exposure == 0.8 && left.globalAdjustments.contrast == 0)
        #expect(left.lensBlur == now.lensBlur, "mode and shape stay together")
        #expect(left.localEdits == [now.localEdits[0]], "an edit changed since stays, the untouched one goes")
    }

    @Test func removingARow() async throws {
        let editor = try await open()
        func row(_ title: String) throws -> Editor.HistoryRow { try #require(editor.historyRows.first { $0.title == title }) }
        editor.change("Exposure") { $0.globalAdjustments.exposure = 0.3 }
        editor.change("Exposure") { $0.globalAdjustments.exposure = 0.6 }
        editor.change("Contrast") { $0.globalAdjustments.contrast = 10 }
        editor.change("Tint") { $0.globalAdjustments.tint = 5 }
        editor.change("Contrast") { $0.globalAdjustments.contrast = 20 }
        let all = editor.state
        #expect(editor.historyRows.map(\.canRemove) == [true, true, false, true, false], "the first Contrast no longer shows, and When Opened isn't a change")
        #expect(editor.historyRows.map(\.start) == [4, 3, 2, 0, 0])

        // Pointing at the button shows the photo without the change.
        (editor.previewedStep, editor.previewedRemoval) = (2, try row("Exposure ×2"))
        #expect(editor.visibleState.globalAdjustments == LayerAdjustment(contrast: 20, tint: 5) && editor.state == all)
        editor.previewedStep = nil
        #expect(editor.previewedRemoval == nil && editor.visibleState == all)

        editor.remove(try row("Exposure ×2"))
        #expect(editor.state.globalAdjustments == LayerAdjustment(contrast: 20, tint: 5) && editor.undoSteps.count == 6 && editor.note == "Removed Exposure")
        let removal = try row("Remove Exposure"), exposure = try row("Exposure ×2")
        #expect(!exposure.canRemove && removal.detail == "+0.60 → 0.00")
        editor.remove(exposure)
        #expect(editor.undoSteps.count == 6, "nothing is left to remove")
        editor.undo()
        #expect(editor.state == all)
        editor.redo()
        editor.change("Shadows") { $0.globalAdjustments.shadows = 9 }
        editor.remove(try row("Remove Exposure"))
        #expect(editor.state.globalAdjustments.exposure == 0.6 && editor.state.globalAdjustments.shadows == 9 && editor.undoSteps.last?.name == "Restore Exposure")

        // An undone row isn't done, so there is nothing to take out. Nor during a drag.
        editor.go(toStep: 3)
        let undone = try row("Tint"), done = try row("Exposure ×2")
        editor.remove(undone)
        editor.update { $0.globalAdjustments.tint = 50 }
        editor.remove(done)
        #expect(editor.undoSteps.count == 3)
    }

    /// Taking Auto or a preset out isn't a correction of Auto's sliders.
    @Test func removingTeachesAutoNothing() async throws {
        let facts = AutoFacts(middle: -2, hasPerson: true, subjects: 1, subjectShare: 0.2, subjectDepth: 0.5, focus: CGPoint(x: 0.4, y: 0.6))
        let editor = try await open(), clean = editor.state
        editor.applyAuto(facts)
        editor.change("Exposure") { $0.globalAdjustments.exposure += 0.3 }
        let learned = try #require(editor.taste.taste.samples.first)

        editor.choosePreset(try #require(Preset.named("Moody")))
        editor.change("Vignette") { $0.vignette.radius = 30 }
        editor.remove(try #require(editor.historyRows.first { $0.name == "Preset Moody" }))
        let same = try #require(editor.taste.taste.samples.first)
        #expect(Taste.sliders.allSatisfy { abs(same.offset[keyPath: $0.0] - learned.offset[keyPath: $0.0]) < 1e-9 })
        #expect(editor.appliedPreset == nil)

        let exposure = editor.state.globalAdjustments.exposure
        editor.remove(try #require(editor.historyRows.first { $0.name == Editor.autoName }))
        #expect(editor.taste.taste.samples.isEmpty)
        #expect(editor.state.globalAdjustments == LayerAdjustment(exposure: exposure) && editor.state.vignette.radius == 30 && editor.state.localEdits == clean.localEdits)
        editor.undo()
        #expect(editor.taste.taste.samples.count == 1)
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

/// The keys in the History list, in a window of its own.
@MainActor @Suite(.serialized)
struct HistoryCanvasTests {
    @Test func arrowsReturnAndDelete() async throws {
        let folder = Fixtures.folder.appending(path: UUID().uuidString), editor = Editor()
        await editor.load(Fixtures.jpeg, editsFolder: folder)
        editor.change("Exposure") { $0.globalAdjustments.exposure = 1 }
        editor.change("Tint") { $0.globalAdjustments.tint = 5 }
        editor.change("Contrast") { $0.globalAdjustments.contrast = 10 }
        let window = NSWindow(contentRect: CGRect(x: 100, y: 100, width: 300, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: HistoryView(editor: editor))
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        try await Task.sleep(for: .seconds(0.3))
        func press(_ code: UInt16, _ character: String) async throws {
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                window.sendEvent(try #require(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                               context: nil, characters: character, charactersIgnoringModifiers: character, isARepeat: false, keyCode: code)))
            }
            try await Task.sleep(for: .seconds(0.3))
        }
        try await press(125, "\u{F701}")
        #expect(editor.previewedStep == 2 && editor.undoSteps.count == 3, "down previews the change before")
        try await press(51, "\u{7F}")
        #expect(editor.undoSteps.last?.name == "Remove Tint" && editor.state.globalAdjustments == LayerAdjustment(exposure: 1, contrast: 10), "the Mac's Delete key")
        try await press(125, "\u{F701}")
        try await press(36, "\r")
        #expect(editor.undoSteps.map(\.name) == ["Exposure"] && editor.redoSteps.count == 3, "Return goes there")
    }
}
