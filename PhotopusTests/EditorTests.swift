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
        /// Beside the private folder, not in it.
        var edits: URL { folder.appendingPathExtension("edits") }
        var sidecar: URL { sidecar(for: (try? Data(contentsOf: photo)) ?? Data()) }
        func sidecar(for data: Data) -> URL { Sidecar(photo: photo, fingerprint: Sidecar.fingerprint(of: data), folder: edits).file }
        init(_ source: URL = Fixtures.jpeg) throws {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: edits, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: source, to: photo)
        }
        func files(_ folder: URL? = nil) throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: (folder ?? self.folder).path).sorted() }
        func lock(_ locked: Bool) throws { try FileManager.default.setAttributes([.posixPermissions: locked ? 0o555 : 0o755], ofItemAtPath: folder.path) }
        @MainActor func open(_ name: String = "scene.jpg") async -> Editor {
            let editor = Editor()
            await editor.load(folder.appending(path: name), editsFolder: edits)
            return editor
        }
    }

    @Test func editsSurviveReopeningAndTheOriginalIsUntouched() async throws {
        let place = try Place(), original = try Data(contentsOf: place.photo)
        let first = await place.open()
        #expect(first.photo != nil && !first.isEdited)
        Sidecar.waitForSaves()
        #expect(try place.files() == ["scene.jpg"] && place.files(place.edits).isEmpty, "opening a photo must not write anything")

        first.change("Everything") { $0.globalAdjustments = .strong }
        Sidecar.waitForSaves()
        let second = await place.open()
        #expect(second.state == first.state && second.isEdited && second.notice == nil)
        #expect(try Data(contentsOf: place.photo) == original)
        #expect(try place.files() == ["scene.jpg"], "nothing is ever written beside a photo")
        #expect(try place.files(place.edits) == [place.sidecar.lastPathComponent])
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
        #expect(Sidecar(photo: editor.url!, fingerprint: end.source!.fingerprint, folder: editor.url!.deletingLastPathComponent().appendingPathExtension("edits")).load() == .edits(end))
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
        // The photo in this place had other contents when it was edited.
        let old = place.sidecar(for: Data("other".utf8))
        try data.write(to: old)

        let fresh = await place.open()
        guard case .otherPhoto(let saved)? = fresh.notice?.choice else { Issue.record("no question asked"); return }
        #expect(!fresh.isEdited)
        fresh.startFresh()
        #expect(try Data(contentsOf: old.appendingPathExtension("backup")) == data)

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
        #expect(try place.files(place.edits) == [place.sidecar.lastPathComponent + ".backup"])
    }

    @Test func aReadOnlyPhotoFolderIsFine() async throws {
        let place = try Place()
        try place.lock(true)
        defer { try? place.lock(false) }
        let first = await place.open()
        first.change("Exposure") { $0.globalAdjustments.exposure = 1.5 }
        Sidecar.waitForSaves()
        #expect(first.notice == nil)
        #expect(await place.open().state == first.state)
    }

    @Test func anEditsFolderThatCannotBeWrittenSaysSo() async throws {
        let place = try Place(), editor = await place.open()
        try FileManager.default.removeItem(at: place.edits)
        try Data().write(to: place.edits)
        editor.change("Exposure") { $0.globalAdjustments.exposure = 1.5 }
        Sidecar.waitForSaves()
        for _ in 0..<50 where editor.notice == nil { try await Task.sleep(for: .milliseconds(10)) }
        #expect(editor.notice?.title == "Unable to save changes." && editor.state.globalAdjustments.exposure == 1.5)
    }

    /// Everything that can happen to a photo in Finder while it is closed.
    @Test func editsFindTheirPhoto() async throws {
        let place = try Place(), files = FileManager.default
        func at(_ name: String) -> URL { place.folder.appending(path: name) }
        func edit(_ name: String, _ value: Double) async {
            let editor = await place.open(name)
            editor.change("Exposure") { $0.globalAdjustments.exposure = value }
            Sidecar.waitForSaves()
        }
        func exposure(_ name: String) async -> Double {
            let editor = await place.open(name)
            #expect(editor.notice == nil && editor.isEdited == (editor.state.globalAdjustments.exposure != 0))
            return editor.state.globalAdjustments.exposure
        }
        await edit("scene.jpg", 1)

        // A copy has edits of its own.
        try files.copyItem(at: at("scene.jpg"), to: at("copy.jpg"))
        #expect(await exposure("copy.jpg") == 0)
        await edit("copy.jpg", -1)
        #expect(await exposure("scene.jpg") == 1)

        // Renamed, changed there, and renamed back.
        try files.createDirectory(at: at("sub"), withIntermediateDirectories: true)
        try files.moveItem(at: at("scene.jpg"), to: at("sub/b.jpg"))
        #expect(await exposure("sub/b.jpg") == 1)
        await edit("sub/b.jpg", 2)
        #expect(await exposure("sub/b.jpg") == 2)
        try files.moveItem(at: at("sub/b.jpg"), to: at("scene.jpg"))
        #expect(await exposure("scene.jpg") == 2)

        // The copy is deleted. Its newer edits are not the original's.
        await edit("copy.jpg", -2)
        try files.removeItem(at: at("copy.jpg"))
        #expect(await exposure("scene.jpg") == 2)

        // Only capitals changed.
        try files.moveItem(at: at("scene.jpg"), to: at("Scene.JPG"))
        #expect(await exposure("Scene.JPG") == 2)
        await edit("Scene.JPG", 3)

        // Another photo takes the old place.
        try files.moveItem(at: at("Scene.JPG"), to: at("c.jpg"))
        try files.copyItem(at: Fixtures.hdr, to: at("Scene.JPG"))
        #expect(await exposure("c.jpg") == 3)
        guard case .otherPhoto? = await place.open("Scene.JPG").notice?.choice else { Issue.record("no question asked"); return }
    }

    /// The folder with a photo and its copy is renamed.
    @Test func copiesMoveTogether() async throws {
        let place = try Place(), a = place.folder.appending(path: "old/a.jpg"), b = place.folder.appending(path: "old/b.jpg")
        try FileManager.default.createDirectory(at: a.deletingLastPathComponent(), withIntermediateDirectories: true)
        for (url, value) in [(a, 1.0), (b, 2)] {
            try FileManager.default.copyItem(at: place.photo, to: url)
            let editor = await place.open("old/" + url.lastPathComponent)
            editor.change("Exposure") { $0.globalAdjustments.exposure = value }
            Sidecar.waitForSaves()
        }
        try FileManager.default.moveItem(at: a.deletingLastPathComponent(), to: place.folder.appending(path: "new"))
        #expect(await place.open("new/a.jpg").state.globalAdjustments.exposure == 1)
        #expect(await place.open("new/b.jpg").state.globalAdjustments.exposure == 2)
    }

    /// Opening looks through the names in the folder.
    @Test func manyEditedPhotos() throws {
        let place = try Place()
        for i in 0..<10_000 { #expect(FileManager.default.createFile(atPath: place.edits.appending(path: Sidecar.fingerprint(of: Data("\(i)".utf8)) + "-0123456789abcdef.photopus").path, contents: nil)) }
        let t = ContinuousClock.now
        #expect(Sidecar(photo: place.photo, fingerprint: "x", folder: place.edits).load() == .nothing)
        print("time 10,000 edited photos: \((ContinuousClock.now - t) / .milliseconds(1)) ms")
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

        func post(_ type: NSEvent.EventType, _ x: CGFloat, clicks: Int = 1) throws {
            // The slider is the lower part of a block about 31 pt high in the middle of the window.
            let event = try #require(NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: 32), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                        windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1))
            NSApp.postEvent(event, atStart: false)
        }
        func send(_ type: NSEvent.EventType, _ x: CGFloat) async throws {
            try post(type, x)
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
        // All at once: a busy computer could otherwise pull the two clicks too far apart.
        for clicks in 1...2 {
            try post(.leftMouseDown, 60, clicks: clicks)
            try post(.leftMouseUp, 60, clicks: clicks)
        }
        for _ in 0..<60 where editor.state.globalAdjustments.contrast != 0 { try await Task.sleep(for: .milliseconds(50)) }
        #expect(editor.state.globalAdjustments.contrast == 0)
        editor.undo()
        #expect(editor.state.globalAdjustments.contrast == dragged)
    }

    /// Most of the window reads the outline. If a drag changed it, or a view read all of `state` through these,
    /// everything would be worked out again for every step: 22 ms instead of 10.
    @Test func draggingLeavesTheRestOfTheWindowAlone() async throws {
        final class Count: @unchecked Sendable { var value = 0 }
        let editor = try await Place().open(), count = Count()
        editor.addEdit(.newRadial)
        let id = editor.selectedID
        editor.update { $0[adjustments: id].contrast = 1 }
        withObservationTracking {
            _ = (editor.outline, editor.selectedID, editor.selectedMask, editor.isEdited, editor.isHDR, editor.isBrushSelected, editor.map(view: CGSize(width: 300, height: 200), backing: 2))
        } onChange: { count.value += 1 }
        for i in 2...50 { editor.update { $0[adjustments: id].contrast = Double(i); $0.vignette.radius = Double(i) } }
        #expect(count.value == 0)
        #expect(editor.outline.changed(id) == [.light] && editor.outline.changed(nil).isEmpty)
        editor.update { $0[adjustments: id].clarity = 5 }
        #expect(count.value == 1 && editor.outline.changed(id) == [.light, .detail])
        editor.commit("Drag")
        editor.undo()
        #expect(editor.outline.changed(id).isEmpty && editor.outline == Outline(editor.state, untouched: EditDocumentState(source: editor.state.source)))
        editor.change("All") { $0.globalAdjustments = .strong }
        #expect(editor.outline.changed(nil) == [.light, .color, .grading, .detail])
    }

    /// Clicking a section's button opens the section and brings it into view.
    @Test func sectionButtonsOpenAndScroll() async throws {
        let editor = try await Place().open()
        let defaults = try #require(UserDefaults(suiteName: "PhotopusSectionTests"))
        defaults.removePersistentDomain(forName: "PhotopusSectionTests")
        defer { defaults.removePersistentDomain(forName: "PhotopusSectionTests") }
        // The histogram sits above the buttons and has its own tests. Without it, the buttons are where the clicks go.
        defaults.set(false, forKey: HistogramView.key)
        let size = CGSize(width: 300, height: 400)
        let window = ActiveWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = EagerView(rootView: AnyView(InspectorView(editor: editor).defaultAppStorage(defaults).frame(width: size.width, height: size.height)))
        window.orderFront(nil)
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(400))

        func scroller(_ view: NSView?) -> NSScrollView? {
            guard let view else { return nil }
            return view as? NSScrollView ?? view.subviews.lazy.compactMap(scroller).first
        }
        /// Edits, Light, Color, Grading and Detail share the width.
        func click(_ index: Int) async throws -> CGFloat {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = try #require(NSEvent.mouseEvent(with: type, location: CGPoint(x: 10 + 56 * (Double(index) + 0.5), y: size.height - 25), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
                NSApp.postEvent(event, atStart: false)
            }
            try await Task.sleep(for: .milliseconds(700))
            return try #require(scroller(window.contentView)).contentView.bounds.minY
        }
        #expect(defaults.object(forKey: "section.detail") == nil, "Detail starts closed")
        let light = try await click(1), color = try await click(2), detail = try await click(4)
        #expect(defaults.bool(forKey: "section.detail"))
        #expect(light < color && color < detail)
        #expect(try await click(0) < light)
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
