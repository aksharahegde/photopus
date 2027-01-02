import AppKit
import CoreImage
import SwiftUI
import Testing
@testable import Photopus

private func largestDifference(_ a: [Float], _ b: [Float]) -> Float { a.count == b.count ? zip(a, b).map { abs($0 - $1) }.max() ?? 0 : .infinity }

/// A wandering line, the same for the same seed.
private func stroke(_ seed: Int, points: Int = 40, size: Double = 0.06, hardness: Double = 0.5, opacity: Double = 0.8, mode: BrushStroke.Mode = .paint) -> BrushStroke {
    var x = 0.2 + 0.6 * abs(sin(Double(seed) * 12.9898)), y = 0.2 + 0.6 * abs(sin(Double(seed) * 78.233)), a = Double(seed)
    return BrushStroke(points: (0..<points).map { i in
        a += 0.3 * sin(Double(i) * 0.7 + Double(seed))
        x += cos(a) * 0.01
        y += sin(a) * 0.01
        return CGPoint(x: (x * 1e5).rounded() / 1e5, y: (y * 1e5).rounded() / 1e5)
    }, size: size, hardness: hardness, opacity: opacity, mode: mode)
}

private func line(_ from: CGPoint, _ to: CGPoint, size: Double = 0.2, hardness: Double = 1, opacity: Double = 1, mode: BrushStroke.Mode = .paint) -> BrushStroke {
    BrushStroke(points: [from, to], size: size, hardness: hardness, opacity: opacity, mode: mode)
}

struct BrushMaskTests {
    private let size = CGSize(width: 600, height: 400)
    private func mask(_ strokes: [BrushStroke], _ size: CGSize? = nil) throws -> CIImage { try #require(BrushMasks().image(strokes, size: size ?? self.size)) }

    @Test func paintedLiveIsTheSameAsRebuilt() throws {
        let live = BrushMasks()
        var done: [BrushStroke] = []
        for i in 1...10 {
            let whole = stroke(i, mode: i % 4 == 0 ? .erase : .paint)
            for n in stride(from: 1, through: whole.points.count, by: 3) {
                var part = whole
                part.points = Array(whole.points.prefix(n))
                _ = live.image(done + [part], size: size, isLive: true)
                live.releaseUnused()
            }
            done.append(whole)
        }
        let painted = try #require(live.image(done, size: size)).pixels()
        #expect(try painted == mask(done).pixels())
        #expect(painted.max()! > 0.5)
        // Undo gives exactly the nine-stroke mask.
        #expect(try #require(live.image(done.dropLast(), size: size)).pixels() == mask(done.dropLast()).pixels())
    }

    @Test func matchesAtPreviewAndFullSize() throws {
        let strokes = (1...8).map { stroke($0, hardness: $0 % 2 == 0 ? 1 : 0.3, mode: $0 % 4 == 0 ? .erase : .paint) }
        let small = try mask(strokes, CGSize(width: 1200, height: 800)), large = try mask(strokes, CGSize(width: 4800, height: 3200))
        let errors = zip(small.pixels(fit: CGSize(width: 300, height: 200)), large.pixels(fit: CGSize(width: 300, height: 200))).map { abs($0 - $1) }
        // Only the one-pixel edge of a hard brush differs.
        #expect(errors.reduce(0, +) / Float(errors.count) < 0.001 && errors.max()! < 0.08)
    }

    @Test func aStrokeNeverExceedsItsOpacity() throws {
        // Forwards, backwards, and across itself.
        let cross = BrushStroke(points: [CGPoint(x: 0.2, y: 0.5), CGPoint(x: 0.8, y: 0.5), CGPoint(x: 0.2, y: 0.5), CGPoint(x: 0.5, y: 0.8), CGPoint(x: 0.5, y: 0.2)],
                                size: 0.1, hardness: 0.5, opacity: 0.4)
        #expect(try abs(mask([cross]).pixels().enumerated().filter { $0.offset % 4 == 0 }.map(\.element).max()! - 0.4) < 0.001)
        #expect(try abs(mask([cross, cross]).pixel(0.5, 0.5)[0] - 0.64) < 0.002, "separate strokes do build up")
    }

    @Test func erasing() throws {
        let paint = line(CGPoint(x: 0.2, y: 0.5), CGPoint(x: 0.8, y: 0.5)), rub = line(CGPoint(x: 0.5, y: 0.5), CGPoint(x: 0.8, y: 0.5), size: 0.3, mode: .erase)
        let left = try mask([paint, rub])
        #expect(left.pixel(0.25, 0.5)[0] == 1 && left.pixel(0.7, 0.5)[0] == 0)
        #expect(try mask([rub]).pixels().enumerated().allSatisfy { $0.offset % 4 == 3 || $0.element == 0 })
        #expect(BrushMasks().image([], size: size) == nil)
    }

    @Test func aClickIsARoundDotTheRightWayUp() throws {
        let dot = try mask([BrushStroke(points: [CGPoint(x: 0.25, y: 0.75)], size: 0.2, hardness: 1, opacity: 1)])
        // 60 px in every direction, although the photo is wider than it is tall.
        for (x, y) in [(1.0, 0.0), (-1, 0), (0, 1), (0, -1), (0.7071, 0.7071)] {
            #expect(dot.pixel(0.25 + x * 56 / 600, 0.75 + y * 56 / 400)[0] == 1 && dot.pixel(0.25 + x * 64 / 600, 0.75 + y * 64 / 400)[0] == 0)
        }
    }

    /// Core Image must never reuse the picture of an earlier mask.
    @Test func theCanvasFollowsEveryChange() async throws {
        let photo = try Photo(url: Fixtures.jpeg), whole = line(CGPoint(x: 0.1, y: 0.5), CGPoint(x: 0.9, y: 0.5), size: 0.1)
        var s = EditDocumentState(), part = whole
        s.localEdits = [LocalEdit(name: "b", mask: .newBrush, adjustments: .init(exposure: 2))]
        let id = s.localEdits[0].id
        // Through the canvas's own context, which keeps results and could mix them up.
        func green(_ x: Double) -> Float {
            let image = Renderer.shared.finished(photo, s, size: .preview, headroom: 1, cacheBefore: id)
            var pixel = [Float](repeating: 0, count: 4)
            Renderer.shared.preview.render(image, toBitmap: &pixel, rowBytes: 16, bounds: CGRect(x: (image.extent.width * x).rounded(), y: (image.extent.height / 2).rounded(), width: 1, height: 1),
                                           format: .RGBAf, colorSpace: Renderer.workingSpace)
            return pixel[1]
        }
        let before = [0.3, 0.5, 0.8].map(green)
        for x in [0.4, 0.6, 0.85] {
            part.points[1].x = x
            s.localEdits[0].mask = .brush(strokes: [part])
            photo.brush.releaseUnused()
            for (at, old) in zip([0.3, 0.5, 0.8], before) { #expect((green(at) > old * 1.05) == (at < x + 0.04), "\(at) \(x)") }
        }
    }

    @Test func memoryIsFreed() throws {
        let masks = BrushMasks()
        _ = masks.image([stroke(1)], size: CGSize(width: 4000, height: 3000))
        _ = masks.image([stroke(1)], size: size)
        #expect(masks.bytes == 24_000_000 + 480_000)
        masks.releaseUnused()
        _ = masks.image([stroke(1)], size: size)
        masks.releaseUnused()
        #expect(masks.bytes == 480_000)
        masks.releaseUnused()
        #expect(masks.bytes == 0)
    }

    @Test(arguments: [Fixtures.jpeg, Fixtures.hdr] + Fixtures.real.prefix(2))
    func theExportMatches(_ url: URL) async throws {
        let photo = try Photo(url: url)
        var s = EditDocumentState(localEdits: Array(fourEdits.suffix(2)))
        s.dynamicRange = photo.isHDR ? .hdr : .sdr
        s.localEdits.append(LocalEdit(name: "Brush", mask: .brush(strokes: (1...6).map { stroke($0, hardness: $0 == 2 ? 1 : 0.4) }), adjustments: .strong))
        let size = CGSize(width: 240, height: 160)
        // A fresh photo, so nothing was drawn at full size before.
        let target = Fixtures.folder.appending(path: "brush-\(UUID()).jpg")
        try Renderer.shared.exportJPEG(try Photo(url: url), s, to: target)
        let preview = Renderer.shared.finished(photo, s, size: .preview, headroom: 1)
        let export = try #require(CIImage(contentsOf: target)).shrunk(to: preview.extent)
        let errors = zip(preview.pixels(fit: size), export.pixels(fit: size)).map { abs(pow(max($0, 0), 1 / 2.2) - pow(max($1, 0), 1 / 2.2)) }.sorted()
        let mean = errors.reduce(0, +) / Float(errors.count), p99 = errors[errors.count * 99 / 100]
        print("value brush export \(url.lastPathComponent): mean \(mean), 99% \(p99)")
        #expect(mean < 0.006 && p99 < 0.03)
    }
}

@MainActor @Suite(.serialized)
struct BrushEditingTests {
    private func open(_ source: URL = Fixtures.jpeg) async throws -> Editor {
        let folder = Fixtures.folder.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: source.lastPathComponent)
        try FileManager.default.copyItem(at: source, to: url)
        let editor = Editor()
        editor.brush = BrushSettings(defaults: UserDefaults(suiteName: "PhotopusTests-\(UUID())")!) // never the user's own
        await editor.load(url, editsFolder: folder)
        return editor
    }

    private func strokes(_ editor: Editor, _ i: Int = 0) -> [BrushStroke] {
        if case .brush(let strokes) = editor.state.localEdits[i].mask { strokes } else { [] }
    }

    @Test func aStrokeIsOneUndoStep() async throws {
        let editor = try await open(), photo = try #require(editor.photo)
        editor.addEdit(.newBrush)
        editor.addEdit(.newBrush)
        #expect(editor.state.localEdits.count == 1, "B twice makes one edit")
        let map = CanvasMap(photo: photo.size, viewport: Viewport(), view: CGSize(width: 900, height: 700), backing: 2), empty = editor.state
        editor.beginStroke(at: CGPoint(x: 300, y: 300), erases: false, map)
        for i in 1...30 { editor.extendStroke(to: CGPoint(x: 300 + 5 * i, y: 300), map) }
        #expect(editor.state == empty && editor.visibleState != empty)
        editor.undo() // ignored until the stroke ends
        #expect(editor.painting != nil && editor.state == empty)
        let live = editor.visibleState
        editor.endStroke()
        #expect(editor.state == live && editor.undoSteps.last?.name == "Brush Stroke")
        editor.undo()
        #expect(editor.state == empty)
        editor.redo()
        #expect(editor.state == live)

        // A copy is independent.
        let first = try #require(editor.selectedID)
        editor.duplicateEdit(first)
        editor.beginStroke(at: CGPoint(x: 400, y: 400), erases: true, map)
        editor.endStroke()
        #expect(strokes(editor, 0).count == 1 && strokes(editor, 1).count == 2 && strokes(editor, 1)[1].mode == .erase)

        Sidecar.waitForSaves()
        let again = Editor()
        await again.load(editor.url!, editsFolder: editor.url!.deletingLastPathComponent())
        #expect(again.state == editor.state)

        editor.toggleEdit(try #require(editor.selectedID))
        editor.beginStroke(at: CGPoint(x: 400, y: 400), erases: false, map)
        #expect(editor.painting == nil)
    }

    @Test func strokesLandUnderThePointer() async throws {
        let editor = try await open(), photo = try #require(editor.photo), view = CGSize(width: 900, height: 700)
        editor.addEdit(.newBrush)
        var cropped = CanvasMap(photo: photo.size, viewport: Viewport(), view: view, backing: 2)
        cropped.crop = Crop(normalizedRect: CGRect(x: 0.1, y: 0.2, width: 0.5, height: 0.6), rotationDegrees: 12)
        let maps = [Viewport(), Viewport(zoom: 2)].map { CanvasMap(photo: photo.size, viewport: $0, view: view, backing: 2) } + [cropped]
        for map in maps {
            let p = CGPoint(x: 333, y: 222)
            editor.beginStroke(at: p, erases: false, map)
            editor.endStroke()
            let back = map.view(try #require(strokes(editor).last).points[0])
            #expect(hypot(back.x - p.x, back.y - p.y) < 0.1)
        }
        let s = strokes(editor)
        #expect(s[1].size < s[0].size / 2, "the same brush paints finer when zoomed in")
    }

    /// The canvas counts in pixels and the pointer in points, so test both kinds of screen.
    @Test(arguments: [1.0, 2]) func pointsAgreeWithTheCanvas(_ backing: Double) async throws {
        let photo = try Photo(url: Fixtures.jpeg), view = CGSize(width: 500, height: 400)
        for viewport in [Viewport(), Viewport(zoom: 1, center: CGPoint(x: 0.4, y: 0.6))] {
            let map = CanvasMap(photo: photo.size, viewport: viewport, view: view, backing: backing), p = CGPoint(x: 320, y: 150)
            var s = EditDocumentState()
            s.localEdits = [LocalEdit(name: "b", mask: .brush(strokes: [BrushStroke(points: [map.source(p)], size: 40 / map.longEdge, hardness: 1, opacity: 1)]))]
            let canvas = CGSize(width: view.width * backing, height: view.height * backing)
            func draw(_ opacity: Double) -> CIImage {
                CanvasMetalView.compose(photo, s, viewport: viewport, canvas: canvas, margin: 24 * backing, headroom: 1, selected: s.localEdits[0].id, maskOpacity: opacity)
            }
            let on = draw(1), off = draw(0)
            func isRed(_ dx: Double, _ dy: Double) -> Bool {
                let x = (p.x + dx) / view.width, y = 1 - (p.y + dy) / view.height
                return on.pixel(x, y) != off.pixel(x, y)
            }
            for (dx, dy) in [(0.0, 0.0), (17, 0), (-17, 0), (0, 17), (0, -17)] { #expect(isRed(dx, dy), "\(dx) \(dy)") }
            for (dx, dy) in [(24.0, 0.0), (-24, 0), (0, 24), (0, -24)] { #expect(!isRed(dx, dy), "\(dx) \(dy)") }
        }
    }

    @Test func theOverlayUsesTheSmallMaskAtFit() async throws {
        let photo = try Photo(url: Fixtures.jpeg)
        var s = EditDocumentState()
        s.localEdits = [LocalEdit(name: "b", mask: .brush(strokes: [stroke(1)]))]
        _ = CanvasMetalView.compose(photo, s, viewport: Viewport(), canvas: CGSize(width: 900, height: 700), margin: 24, headroom: 1, selected: s.localEdits[0].id, maskOpacity: 1)
        #expect(photo.brush.bytes == 2560 * 1707 * 2)
        // The original has no edits, so there is no mask to show over it.
        func original(_ opacity: Double) -> [Float] {
            CanvasMetalView.compose(photo, .init(), viewport: Viewport(), canvas: CGSize(width: 90, height: 70), margin: 4, headroom: 1, selected: s.localEdits[0].id, maskOpacity: opacity).pixels()
        }
        #expect(original(1) == original(0))
    }

    @Test func opensFilesSavedBefore() throws {
        var s = EditDocumentState(localEdits: fourEdits)
        s.source = SourceInfo(fingerprint: "x", width: 1, height: 1)
        let photo = Fixtures.folder.appending(path: "old.jpg"), sidecar = Sidecar(photo: photo, fingerprint: "x", folder: Fixtures.folder)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(s).write(to: sidecar.file)
        #expect(sidecar.load() == .edits(s))
    }

    @Test func settingsAreRemembered() {
        let defaults = UserDefaults(suiteName: "PhotopusTests-\(UUID())")!, brush = BrushSettings(defaults: defaults)
        #expect(brush.size == 60)
        brush.resize(up: true)
        brush.hardness = 80
        #expect(brush.size == 69 && BrushSettings(defaults: defaults).size == 69 && BrushSettings(defaults: defaults).hardness == 80)
        for _ in 0..<60 { brush.resize(up: false) }
        #expect(brush.size == 2)
        for _ in 0..<60 { brush.resize(up: true) }
        #expect(brush.size == 400)
    }

    /// B, O and H are menu shortcuts without Command. macOS must offer them to a name being typed first. The test uses G, which no menu owns.
    @Test func plainMenuShortcutsLeaveTypingAlone() throws {
        final class Target: NSObject { var fired = 0; @objc func fire() { fired += 1 } }
        let target = Target(), item = NSMenuItem(title: "Test", action: #selector(Target.fire), keyEquivalent: "g"), menu = try #require(NSApp.mainMenu?.items.first?.submenu)
        item.keyEquivalentModifierMask = []
        item.target = target
        menu.addItem(item)
        defer { menu.removeItem(item) }
        // This kind of panel takes keys without bringing the app forward.
        let panel = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 200, height: 40), styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        let text = NSTextView(frame: CGRect(x: 0, y: 0, width: 200, height: 40))
        panel.contentView?.addSubview(text)
        panel.makeKeyAndOrderFront(nil)
        defer { panel.close() }
        func press() throws {
            NSApp.sendEvent(try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                                                          context: nil, characters: "g", charactersIgnoringModifiers: "g", isARepeat: false, keyCode: 5)))
        }
        panel.makeFirstResponder(text)
        try press()
        #expect(text.string == "g" && target.fired == 0)
        panel.makeFirstResponder(nil)
        try press()
        #expect(text.string == "g" && target.fired == 1)
    }

    @Test func realMouseAndKeys() async throws {
        let editor = try await open(), size = CGSize(width: 600, height: 440)
        editor.addEdit(.newBrush)
        let window = BrushWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        // A plain view holds the canvas, so the text view below can sit next to it: SwiftUI warns when one is added inside its own view.
        let root = NSView(frame: CGRect(origin: .zero, size: size)), host = BrushHost(rootView: AnyView(CanvasView(editor: editor).overlay { MaskHandles(editor: editor) }.frame(width: size.width, height: size.height)))
        host.frame = root.bounds
        root.addSubview(host)
        window.contentView = root
        window.orderFront(nil)
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(300))
        let canvas = try #require(editor.canvas)
        window.makeFirstResponder(canvas)
        editor.viewport = Viewport(zoom: 1)
        try await Task.sleep(for: .milliseconds(100))
        var isPanning = false
        func mouse(_ type: NSEvent.EventType, _ x: Double, _ y: Double, _ flags: NSEvent.ModifierFlags = [], clicks: Int = 1) async throws {
            // Made-up events have no movement of their own, which panning needs.
            if type == .leftMouseDragged, isPanning {
                let moved = try #require(CGEvent(mouseEventSource: nil, mouseType: .leftMouseDragged, mouseCursorPosition: .zero, mouseButton: .left))
                moved.setDoubleValueField(.mouseEventDeltaX, value: 20)
                canvas.mouseDragged(with: try #require(NSEvent(cgEvent: moved)))
                return
            }
            // Straight to the canvas: macOS keeps the first click in an inactive window from views, as it should.
            let event = try #require(NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: y), modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                                            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1))
            switch type {
            case .leftMouseDown: canvas.mouseDown(with: event)
            case .leftMouseDragged: canvas.mouseDragged(with: event)
            default: canvas.mouseUp(with: event)
            }
            try await Task.sleep(for: .milliseconds(25))
        }
        func key(_ type: NSEvent.EventType, _ text: String, _ code: UInt16) async throws {
            NSApp.postEvent(try #require(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                          windowNumber: window.windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)), atStart: false)
            try await Task.sleep(for: .milliseconds(25))
        }
        func drag(_ flags: NSEvent.ModifierFlags = []) async throws {
            try await mouse(.leftMouseDown, 200, 200, flags)
            for i in 1...5 { try await mouse(.leftMouseDragged, 200 + 20 * Double(i), 200 + 10 * Double(i), flags) }
        }

        #expect(window.contentView?.hitTest(CGPoint(x: 200, y: 200)) === canvas, "nothing covers the canvas")
        let viewport = editor.viewport, steps = editor.undoSteps.count
        try await drag()
        #expect(editor.painting?.stroke.points.count == 6 && canvas.isPainting && !NSEvent.isMouseCoalescingEnabled)
        try await mouse(.leftMouseUp, 300, 250)
        #expect(strokes(editor).count == 1 && editor.undoSteps.count == steps + 1 && editor.viewport == viewport && NSEvent.isMouseCoalescingEnabled)
        try #require(strokes(editor).count == 1)
        let map = CanvasMap(photo: editor.photo!.size, viewport: viewport, view: size, backing: window.backingScaleFactor), end = map.view(strokes(editor)[0].points.last!)
        #expect(hypot(end.x - 300, end.y - (440 - 250)) < 0.5)

        try await drag(.option)
        try await mouse(.leftMouseUp, 300, 250, .option)
        try await drag()
        try await mouse(.leftMouseUp, 300, 250)
        #expect(strokes(editor).map(\.mode) == [.paint, .erase, .paint])

        // Space moves the photo, and painting returns when it is let go.
        try await key(.keyDown, " ", 49)
        #expect(!editor.showsOriginal)
        isPanning = true
        try await drag()
        try await mouse(.leftMouseUp, 300, 250)
        isPanning = false
        try await key(.keyUp, " ", 49)
        #expect(strokes(editor).count == 3 && editor.viewport != viewport)
        let moved = editor.viewport
        try await mouse(.leftMouseDown, 200, 200)
        try await mouse(.leftMouseUp, 200, 200)
        try await mouse(.leftMouseDown, 200, 200, clicks: 2)
        try await mouse(.leftMouseUp, 200, 200, clicks: 2)
        #expect(strokes(editor).count == 5 && editor.viewport == moved, "a double-click paints twice and does not zoom")

        let brush = editor.brush.size
        try await key(.keyDown, "]", 30)
        #expect(editor.brush.size > brush)
        try await key(.keyDown, "[", 33)
        try await key(.keyDown, "[", 33)
        #expect(editor.brush.size < brush)

        // Not while a name is typed.
        let text = NSTextView(frame: CGRect(x: 0, y: 0, width: 200, height: 40)), now = editor.brush.size
        window.contentView?.addSubview(text)
        window.makeFirstResponder(text)
        try await key(.keyDown, "]", 30)
        try await key(.keyDown, " ", 49)
        #expect(editor.brush.size == now)
        window.makeFirstResponder(canvas)
        text.removeFromSuperview()

        // The fade ends, and nothing is drawn after it.
        try await drag()
        try await mouse(.leftMouseUp, 300, 250)
        try await Task.sleep(for: .milliseconds(1000))
        #expect(!canvas.needsDisplay && !canvas.isPainting)
    }
}

/// A Mac window ignores the first click while inactive. Accepting it avoids taking over the screen.
private final class BrushWindow: NSWindow { override var isKeyWindow: Bool { true } }
private final class BrushHost: NSHostingView<AnyView> { override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true } }
