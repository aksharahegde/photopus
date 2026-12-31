import AppKit
import CoreImage
import SwiftUI
import Testing
@testable import Photopus

@MainActor
struct EditorTests {
    /// A private folder holding one copy of the test photo.
    private struct Place {
        let folder = Fixtures.folder.appending(path: UUID().uuidString)
        var photo: URL { folder.appending(path: "scene.jpg") }
        var sidecar: URL { folder.appending(path: "scene.jpg.photopus") }
        var fallback: URL { folder.appending(path: "fallback") }
        init(_ source: URL = Fixtures.jpeg) throws {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: source, to: photo)
        }
        func files() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() }
        func lock(_ locked: Bool) throws { try FileManager.default.setAttributes([.posixPermissions: locked ? 0o555 : 0o755], ofItemAtPath: folder.path) }
        @MainActor func open() async -> Editor {
            let editor = Editor()
            await editor.load(photo, fallbackFolder: fallback)
            return editor
        }
    }

    @Test func editsSurviveReopeningAndTheOriginalIsUntouched() async throws {
        let place = try Place(), original = try Data(contentsOf: place.photo)
        let first = await place.open()
        #expect(first.photo != nil && !first.isEdited)
        Sidecar.waitForSaves()
        #expect(try place.files() == ["scene.jpg"], "opening a photo must not write anything")

        first.change("Everything") { $0.globalAdjustments = .strong }
        Sidecar.waitForSaves()
        let second = await place.open()
        #expect(second.state == first.state && second.isEdited && second.notice == nil)
        #expect(try Data(contentsOf: place.photo) == original)
        #expect(try !String(contentsOf: place.sidecar, encoding: .utf8).contains(place.folder.lastPathComponent), "no file paths in the sidecar")
    }

    @Test func aLongDragIsOneUndoStep() async throws {
        let editor = try await Place().open()
        let start = editor.state
        for i in 1...200 { editor.update { $0.globalAdjustments.exposure = Double(i) / 100 } }
        editor.commit("Exposure")
        let end = editor.state
        #expect(end.globalAdjustments.exposure == 2 && editor.undoSteps.map(\.name) == ["Exposure"])
        editor.undo()
        #expect(editor.state == start && editor.undoSteps.isEmpty)
        editor.redo()
        #expect(editor.state == end && editor.redoSteps.isEmpty)
        // The saved file follows undo and redo.
        Sidecar.waitForSaves()
        #expect(Sidecar(photo: editor.url!, fingerprint: end.source!.fingerprint).load() == .edits(end))
    }

    @Test func aDragBackToTheStartIsNoStep() async throws {
        let editor = try await Place().open()
        editor.update { $0.globalAdjustments.contrast = 40 }
        editor.update { $0.globalAdjustments.contrast = 0 }
        editor.commit("Contrast")
        #expect(editor.undoSteps.isEmpty && !editor.isEdited)
    }

    @Test func doubleClickResetIsOneStep() async throws {
        let editor = try await Place().open()
        editor.change("Contrast") { $0.globalAdjustments.contrast = 30 }
        try await Task.sleep(for: .seconds(NSEvent.doubleClickInterval + 0.05))
        editor.change("Contrast") { $0.globalAdjustments.contrast = -70 } // the first click jumps the knob
        editor.resetAfterDoubleClick("Contrast") { $0.globalAdjustments.contrast = 0 }
        #expect(editor.state.globalAdjustments.contrast == 0)
        editor.undo()
        #expect(editor.state.globalAdjustments.contrast == 30)
    }

    @Test func aNewerSidecarIsNeverTouched() async throws {
        let place = try Place()
        let text = #"{"schemaVersion": 999, "somethingNew": true}"#
        try text.write(to: place.sidecar, atomically: true, encoding: .utf8)
        let editor = await place.open()
        #expect(!editor.canEdit && editor.notice != nil && editor.photo != nil)
        editor.change("Exposure") { $0.globalAdjustments.exposure = 1 }
        Sidecar.waitForSaves()
        #expect(try String(contentsOf: place.sidecar, encoding: .utf8) == text)
        #expect(!editor.isEdited)
    }

    @Test func aDifferentPhotoAsksFirst() async throws {
        let place = try Place()
        var other = EditDocumentState()
        other.source = SourceInfo(fingerprint: "something else", width: 1, height: 1)
        other.globalAdjustments.exposure = 2
        let data = try JSONEncoder().encode(other)
        try data.write(to: place.sidecar)

        let fresh = await place.open()
        guard case .otherPhoto(let saved)? = fresh.notice?.choice else { Issue.record("no question asked"); return }
        #expect(!fresh.isEdited)
        fresh.startFresh()
        #expect(try Data(contentsOf: place.sidecar.appendingPathExtension("backup")) == data)

        fresh.applyAnyway(saved)
        Sidecar.waitForSaves()
        let again = await place.open()
        #expect(again.notice == nil && again.state.globalAdjustments.exposure == 2)
    }

    @Test func aDamagedSidecarIsKept() async throws {
        let place = try Place()
        try "{ not json".write(to: place.sidecar, atomically: true, encoding: .utf8)
        let editor = await place.open()
        #expect(editor.canEdit && !editor.isEdited && editor.notice != nil)
        #expect(try place.files() == ["scene.jpg", "scene.jpg.photopus.backup"])
    }

    @Test func aReadOnlyFolderFallsBack() async throws {
        let place = try Place()
        try FileManager.default.createDirectory(at: place.fallback, withIntermediateDirectories: true)
        try place.lock(true)
        defer { try? place.lock(false) }
        let first = await place.open()
        first.change("Exposure") { $0.globalAdjustments.exposure = 1.5 }
        Sidecar.waitForSaves()
        #expect(try !place.files().contains("scene.jpg.photopus") && first.notice == nil)
        let second = await place.open()
        #expect(second.state == first.state)
    }

    @Test func exportCannotReplaceTheOriginal() async throws {
        let place = try Place(), original = try Data(contentsOf: place.photo)
        let editor = await place.open()
        await editor.export(to: place.photo)
        #expect(editor.notice != nil)
        #expect(try Data(contentsOf: place.photo) == original)
        editor.notice = nil
        let target = place.folder.appending(path: "out.jpg")
        await editor.export(to: target)
        #expect(editor.notice == nil && FileManager.default.fileExists(atPath: target.path))
    }

    /// Privacy: camera metadata, and location above all, must not leak through the basic export.
    @Test(arguments: [Fixtures.jpeg] + Fixtures.real.prefix(1)) func exportHasNoLocation(_ url: URL) throws {
        let target = Fixtures.folder.appending(path: UUID().uuidString + ".jpg")
        try Renderer.shared.exportJPEG(Photo(url: url), .init(), to: target)
        let source = try #require(CGImageSourceCreateWithURL(target as CFURL, nil))
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        #expect(properties != nil && properties?[kCGImagePropertyGPSDictionary] == nil)
    }

    @Test func overlayMarksOnlyHDRAreas() throws {
        let photo = try Photo(url: Fixtures.hdr), size = CGSize(width: 1500, height: 1000)
        var state = EditDocumentState()
        state.dynamicRange = .hdr
        let f = Viewport().frame(photo: photo.size, canvas: size, margin: 48)
        func difference(_ x: Double, _ y: Double) -> Int {
            func pixels(_ stripes: CGFloat?) -> [Float] {
                CanvasMetalView.compose(photo, state, viewport: Viewport(), canvas: size, margin: 48, headroom: 1, stripes: stripes)
                    .cropped(to: CGRect(x: Int(f.minX + f.width * x), y: Int(f.minY + f.height * y), width: 40, height: 40)).pixels()
            }
            return zip(pixels(nil), pixels(12)).filter { abs($0 - $1) > 0.1 }.count
        }
        #expect(difference(0.8, 0.72) > 500) // brighter than white
        #expect(difference(0.2, 0.2) == 0)   // grey

        // The same rule on exact values.
        for (value, marked) in [(1.5, true), (0.9, false)] {
            let patch = Fixtures.color(value, value, value).cropped(to: CGRect(x: 0, y: 0, width: 32, height: 32))
            let alpha = Kernels.hdrStripes(patch, CIVector(x: 1, y: 1, z: 0, w: 1), Float(12)).pixels()
            #expect(stride(from: 3, to: alpha.count, by: 4).contains { alpha[$0] > 0 } == marked)
        }
    }

    @Test(arguments: [("+25", 25.0), ("-12", -12), ("\u{2212}12", -12), (" 7 ", 7), ("3,4", 3), ("900", 100), ("-900", -100)])
    func typedNumbers(_ text: String, _ expected: Double) {
        #expect(NumberField.parse(text, 0, -100...100) == expected)
    }

    @Test func badNumbersAreIgnored() {
        #expect(NumberField.parse("", 0, -100...100) == nil && NumberField.parse("abc", 0, -100...100) == nil && NumberField.parse("nan", 0, -100...100) == nil)
        #expect(NumberField.format(0.35, 2, signed: true) == "+0.35" && NumberField.format(-12, 0, signed: true) == "-12")
        #expect(NumberField.rounded(-0.2, 0, -100...100).sign == .plus)
    }

    @Test func wheelPositionsRoundTrip() {
        for hue in stride(from: 0.0, to: 1, by: 0.07) {
            for saturation in [0.1, 0.5, 1] {
                var grade = ToneGrade()
                grade.move(to: ToneGrade(hue: hue, saturation: saturation).knob)
                #expect(abs(grade.hue - hue) < 1e-9 && abs(grade.saturation - saturation) < 1e-9)
            }
        }
        var kept = ToneGrade(hue: 0.4, saturation: 0.2)
        kept.move(to: CGPoint(x: 5, y: 0), keepingHue: true)
        #expect(kept.hue == 0.4 && kept.saturation == 1)
    }

    /// Real mouse events on the real control, because SwiftUI could change how it delivers them.
    @Test func sliderDragAndDoubleClick() async throws {
        let editor = try await Place().open()
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 300, height: 80), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: AdjustmentSlider(name: "Contrast", value: \.globalAdjustments.contrast, editor: editor).frame(width: 300, height: 80))
        window.orderFront(nil)
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(300))

        func send(_ type: NSEvent.EventType, _ x: CGFloat, clicks: Int = 1) async throws {
            // The slider is the lower part of a block about 31 pt high in the middle of the window.
            let event = try #require(NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: 32), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                        windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1))
            NSApp.postEvent(event, atStart: false)
            try await Task.sleep(for: .milliseconds(30))
        }
        try await send(.leftMouseDown, 150)
        for x in stride(from: 155.0, through: 225, by: 10) { try await send(.leftMouseDragged, x) }
        #expect(editor.undoSteps.isEmpty, "nothing is recorded until release")
        try await send(.leftMouseUp, 225)
        let dragged = editor.state.globalAdjustments.contrast
        #expect((40...60).contains(dragged))
        #expect(editor.undoSteps.count == 1)

        try await Task.sleep(for: .seconds(NSEvent.doubleClickInterval + 0.1))
        for clicks in 1...2 {
            try await send(.leftMouseDown, 60, clicks: clicks)
            try await send(.leftMouseUp, 60, clicks: clicks)
        }
        try await Task.sleep(for: .milliseconds(200))
        #expect(editor.state.globalAdjustments.contrast == 0)
        editor.undo()
        #expect(editor.state.globalAdjustments.contrast == dragged)
    }

    @Test func holdingMShowsTheOriginal() async throws {
        let editor = try await Place().open()
        editor.change("Exposure") { $0.globalAdjustments.exposure = 2 }
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: CanvasView(editor: editor).frame(width: 300, height: 200))
        window.orderFront(nil)
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(200))
        func key(_ type: NSEvent.EventType) async throws {
            let event = try #require(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                      context: nil, characters: "m", charactersIgnoringModifiers: "m", isARepeat: false, keyCode: 46))
            NSApp.postEvent(event, atStart: false)
            try await Task.sleep(for: .milliseconds(50))
        }
        try await key(.keyDown)
        #expect(editor.showsOriginal && editor.visibleState.globalAdjustments == LayerAdjustment())
        try await key(.keyUp)
        #expect(!editor.showsOriginal && editor.visibleState == editor.state && editor.isEdited)
    }
}
