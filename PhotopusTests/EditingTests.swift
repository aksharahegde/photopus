import AppKit
import CoreImage
import SwiftUI
import Testing
@testable import Photopus

@MainActor
struct EditingTests {
    private func open(_ source: URL = Fixtures.jpeg) async throws -> Editor {
        let folder = Fixtures.folder.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: source.lastPathComponent)
        try FileManager.default.copyItem(at: source, to: url)
        let editor = Editor()
        await editor.load(url, fallbackFolder: folder)
        return editor
    }

    @Test func everyListActionIsOneUndoStep() async throws {
        let editor = try await open()
        editor.addEdit(.newLinear)
        let first = try #require(editor.selectedID)
        editor.addEdit(.newLinear)
        let second = try #require(editor.selectedID)
        #expect(editor.state.localEdits.map(\.name) == ["Linear Gradient", "Linear Gradient 2"])

        let actions: [(String, () -> Void)] = [
            ("move", { editor.moveEdit(first, by: 1) }), ("rename", { editor.renameEdit(first, to: " Sky ") }), ("toggle", { editor.toggleEdit(first) }),
            ("adjust", { editor.change("Exposure") { $0[adjustments: first].exposure = 1 } }), ("duplicate", { editor.duplicateEdit(first) }),
            ("reset", { editor.resetEdit(first) }), ("delete", { editor.deleteEdit(first) }),
        ]
        for (name, action) in actions {
            let before = editor.state, steps = editor.undoSteps.count
            action()
            let after = editor.state
            #expect(after != before && editor.undoSteps.count == steps + 1, "\(name)")
            editor.undo()
            #expect(editor.state == before, "\(name)")
            editor.redo()
            #expect(editor.state == after, "\(name)")
        }
        #expect(editor.state.localEdits.map(\.name) == ["Linear Gradient 2", "Sky 2"])
        #expect(Set(editor.state.localEdits.map(\.id)).count == 2 && editor.state.localEdits[0].id == second)

        Sidecar.waitForSaves()
        let again = Editor()
        await again.load(editor.url!, fallbackFolder: editor.url!.deletingLastPathComponent())
        #expect(again.state == editor.state)
    }

    @Test func selectionFallsBackToGlobal() async throws {
        let editor = try await open()
        editor.addEdit(.newRadial)
        let id = try #require(editor.selectedID), steps = editor.undoSteps.count
        editor.selectedID = nil
        editor.selectedID = id
        #expect(editor.undoSteps.count == steps, "selecting is not an undo step")
        editor.undo()
        #expect(editor.selectedID == nil)
        editor.change("Exposure") { $0[adjustments: editor.selectedID].exposure = 1 }
        #expect(editor.state.globalAdjustments.exposure == 1)
        // Nothing breaks if the interface still asks for the removed edit.
        editor.change("Exposure") { $0[adjustments: id].exposure = 2 }
        #expect(editor.state.localEdits.isEmpty && editor.state[edit: id].name.isEmpty)
    }

    @Test func aResetTouchesOnlyTheSelectedEdit() async throws {
        let editor = try await open()
        editor.addEdit(.newRadial)
        let id = editor.selectedID
        editor.change("a") { $0.globalAdjustments = .strong; $0[adjustments: id] = .strong }
        editor.resetEdit(id)
        #expect(editor.state.globalAdjustments == .strong && editor.state[adjustments: id] == LayerAdjustment() && editor.state.localEdits[0].mask == .newRadial)
    }

    @Test(arguments: [0.0, 12, -45]) func pointsReturnThroughCropAndZoom(_ degrees: Double) {
        let photo = CGSize(width: 4000, height: 3000), view = CGSize(width: 900, height: 700)
        var zoomed = Viewport(zoom: 2)
        zoomed.center = CGPoint(x: 0.3, y: 0.6)
        for viewport in [Viewport(), zoomed] {
            var map = CanvasMap(photo: photo, viewport: viewport, view: view, backing: 1)
            map.crop = Crop(normalizedRect: CGRect(x: 0.1, y: 0.2, width: 0.5, height: 0.6), rotationDegrees: degrees)
            for p in [CGPoint(x: 0.2, y: 0.9), CGPoint(x: 0.7, y: 0.1), .zero] {
                let back = map.source(map.view(p))
                #expect(abs(back.x - p.x) < 1e-9 && abs(back.y - p.y) < 1e-9)
            }
        }
        // The bottom left of the photo is at the bottom left of its frame, where y is largest.
        let plain = CanvasMap(photo: photo, viewport: Viewport(), view: view, backing: 1)
        #expect(abs(plain.view(.zero).x - plain.frame.minX) < 1e-6 && abs(plain.view(.zero).y - plain.frame.maxY) < 1e-6)
    }

    /// Whatever is dragged, the handle must end up under the pointer.
    @Test func handlesFollowThePointer() throws {
        let map = CanvasMap(photo: CGSize(width: 4000, height: 3000), viewport: Viewport(), view: CGSize(width: 900, height: 700), backing: 1)
        for start in [Mask.linearGradient(start: CGPoint(x: 0.3, y: 0.7), end: CGPoint(x: 0.6, y: 0.4), feather: 0.5),
                      .radialGradient(center: CGPoint(x: 0.4, y: 0.5), radii: CGSize(width: 0.2, height: 0.1), rotation: 25, feather: 0.5, inverted: false)] {
            for handle in start.handles {
                var mask = start
                let from = try #require(mask.position(handle, map)), center = try #require(mask.position(.center, map))
                // Outwards for size handles, sideways for rotation, anywhere for the centre.
                let out = (from - center).unit
                let to = switch handle {
                case .center: from + CGPoint(x: 37, y: -21)
                case .rotation: center + CGPoint(x: -out.y, y: out.x) * hypot(from.x - center.x, from.y - center.y)
                default: from + out * 30
                }
                mask.drag(handle, to: to, map)
                let end = try #require(mask.position(handle, map))
                #expect(hypot(end.x - to.x, end.y - to.y) < 0.01, "\(handle)")
                if handle != .center {
                    let still = try #require(mask.position(.center, map))
                    #expect(hypot(still.x - center.x, still.y - center.y) < 0.01, "\(handle)")
                }
            }
        }
    }

    /// The outline drawn over the photo must agree with the mask that is rendered.
    @Test func outlineMatchesTheRenderedMask() throws {
        let photo = CGSize(width: 1200, height: 900), map = CanvasMap(photo: photo, viewport: Viewport(), view: CGSize(width: 900, height: 700), backing: 1)
        let mask = Mask.radialGradient(center: CGPoint(x: 0.4, y: 0.55), radii: CGSize(width: 0.2, height: 0.08), rotation: 35, feather: 0.05, inverted: false)
        let image = try #require(mask.gradient(in: CGRect(origin: .zero, size: photo))), center = try #require(mask.position(.center, map))
        for handle in [Mask.Handle.right, .left, .top, .bottom] {
            let edge = try #require(mask.position(handle, map))
            let inside = map.source(center + (edge - center) * 0.9), outside = map.source(center + (edge - center) * 1.1)
            #expect(image.pixel(inside.x, inside.y)[0] > 0.99 && image.pixel(outside.x, outside.y)[0] < 0.01, "\(handle)")
        }
        let line = Mask.linearGradient(start: CGPoint(x: 0.2, y: 0.8), end: CGPoint(x: 0.6, y: 0.5), feather: 0.4)
        let ramp = try #require(line.gradient(in: CGRect(origin: .zero, size: photo)))
        for (handle, value) in [(Mask.Handle.softStart, Float(1)), (.center, 0.5), (.softEnd, 0)] {
            let p = map.source(try #require(line.position(handle, map)))
            #expect(abs(ramp.pixel(p.x, p.y)[0] - value) < 0.02, "\(handle)")
        }
    }

    @Test func overlayAppearsOnlyOnTheCanvas() async throws {
        let editor = try await open(), size = CGSize(width: 900, height: 700)
        editor.addEdit(.newLinear)
        let photo = try #require(editor.photo), id = editor.selectedID
        func canvas(_ shows: Bool) -> [Float] {
            CanvasMetalView.compose(photo, editor.state, viewport: Viewport(), canvas: size, margin: 48, headroom: 1, selected: id, maskOpacity: shows ? 1 : 0).pixel(0.5, 0.85)
        }
        #expect(canvas(true)[1] < canvas(false)[1] * 0.7) // red covers half of the green
        // A neutral edit exports the same photo as no edit at all, overlay or not.
        editor.showsMask = true
        let target = editor.url!.deletingLastPathComponent().appending(path: "out.jpg"), plain = editor.url!.deletingLastPathComponent().appending(path: "plain.jpg")
        await editor.export(to: target)
        try Renderer.shared.exportJPEG(photo, .init(), to: plain)
        #expect(try Data(contentsOf: target) == Data(contentsOf: plain))
    }

    @Test func exportWaitsForTheSubject() async throws {
        guard let url = Fixtures.real.first else { return }
        let editor = try await open(url)
        editor.change("Add") { $0.localEdits = [LocalEdit(name: "Subject", mask: .subject, adjustments: .init(exposure: 3))] }
        let folder = editor.url!.deletingLastPathComponent(), early = folder.appending(path: "early.jpg"), late = folder.appending(path: "late.jpg")
        await editor.export(to: early)
        while editor.subject == .finding { try await Task.sleep(for: .milliseconds(20)) }
        #expect(editor.subject == .found)
        await editor.export(to: late)
        #expect(try Data(contentsOf: early) == Data(contentsOf: late))
    }

    @Test func deleteWhileTypingKeepsTheEdit() async throws {
        let editor = try await open()
        editor.addEdit(.newRadial)
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 300, height: 100), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let text = NSTextView(frame: CGRect(x: 0, y: 0, width: 200, height: 40))
        text.string = "Sky"
        window.contentView?.addSubview(text)
        defer { window.close() }
        window.makeFirstResponder(text)
        #expect(EditCommands.deleteInText(window.firstResponder) && text.string == "Sk")
        window.makeFirstResponder(nil)
        #expect(!EditCommands.deleteInText(window.firstResponder))
    }

    /// Real mouse events, because the handles sit on top of a view that pans.
    @Test func mouseSelectsRowsAndDragsHandles() async throws {
        let editor = try await open()
        editor.addEdit(.newRadial)
        let id = try #require(editor.selectedID), photo = try #require(editor.photo), size = CGSize(width: 600, height: 440)
        func show(_ view: some View, _ size: CGSize) async throws -> NSWindow {
            let window = ActiveWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = EagerView(rootView: AnyView(view.frame(width: size.width, height: size.height)))
            window.orderFront(nil)
            try await Task.sleep(for: .milliseconds(300))
            return window
        }
        /// `p` has y down, like SwiftUI.
        func send(_ type: NSEvent.EventType, _ p: CGPoint, _ window: NSWindow) async throws {
            let height = try #require(window.contentView).bounds.height
            NSApp.postEvent(try #require(NSEvent.mouseEvent(with: type, location: CGPoint(x: p.x, y: height - p.y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)), atStart: false)
            try await Task.sleep(for: .milliseconds(30))
        }

        let canvas = try await show(CanvasView(editor: editor).overlay { MaskHandles(editor: editor) }, size)
        editor.canvas?.viewport = Viewport(zoom: 1) // zoomed in, so a drag that misses would pan
        try await Task.sleep(for: .milliseconds(100))
        let map = CanvasMap(photo: photo.size, viewport: editor.viewport, view: size, backing: canvas.backingScaleFactor), viewport = editor.viewport
        let from = try #require(editor.state[edit: id].mask.position(.center, map)), steps = editor.undoSteps.count
        try await send(.leftMouseDown, from, canvas)
        for i in 1...5 { try await send(.leftMouseDragged, from + CGPoint(x: 12.0 * Double(i), y: 6.0 * Double(i)), canvas) }
        #expect(editor.isAdjustingMask)
        try await send(.leftMouseUp, from + CGPoint(x: 60, y: 30), canvas)
        let to = try #require(editor.state[edit: id].mask.position(.center, map))
        #expect(hypot(to.x - from.x - 60, to.y - from.y - 30) < 1.5)
        #expect(editor.viewport == viewport && editor.undoSteps.count == steps + 1 && !editor.isAdjustingMask)
        canvas.close()

        let list = try await show(EditList(editor: editor), CGSize(width: 260, height: 200))
        // Rows are 28 pt high. Find the first by trying down the middle.
        for y in stride(from: 10.0, to: 190, by: 14) where editor.selectedID != nil {
            try await send(.leftMouseDown, CGPoint(x: 90, y: y), list)
            try await send(.leftMouseUp, CGPoint(x: 90, y: y), list)
        }
        #expect(editor.selectedID == nil, "clicking Global selects it")
        list.close()
    }
}

/// A Mac window ignores the first click while inactive. Accepting it avoids taking over the screen.
private final class ActiveWindow: NSWindow {
    override var isKeyWindow: Bool { true }
}

private final class EagerView: NSHostingView<AnyView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
