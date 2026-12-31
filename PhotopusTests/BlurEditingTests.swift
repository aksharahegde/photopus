import AppKit
import CoreImage
import SwiftUI
import Testing
@testable import Photopus

@MainActor @Suite(.serialized)
struct BlurEditingTests {
    private func open() async throws -> Editor {
        let folder = Fixtures.folder.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: "scene.jpg")
        try FileManager.default.copyItem(at: Fixtures.jpeg, to: url)
        let editor = Editor()
        await editor.load(url, fallbackFolder: folder)
        return editor
    }

    private func waitForDepth(_ editor: Editor) async throws {
        for _ in 0..<400 where editor.depth == .unknown || editor.depth == .finding { try await Task.sleep(for: .milliseconds(20)) }
    }

    @Test func everyChangeIsOneStepAndIsSaved() async throws {
        let editor = try await open()
        #expect(editor.depth == .unknown, "the model is not loaded before it is needed")
        editor.tab = .effects
        #expect(editor.depth == .finding)
        let actions: [(String, () -> Void)] = [
            ("on", { editor.turnBlur(on: true) }), ("strength", { editor.change("Strength") { $0.lensBlur.intensity = 80 } }),
            ("radial", { editor.setBlurMode(.radial) }), ("linear", { editor.setBlurMode(.linear) }), ("off", { editor.turnBlur(on: false) }), ("on", { editor.turnBlur(on: true) }),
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
        #expect(editor.state.lensBlur.intensity == 80, "turning it off keeps the settings")
        #expect(editor.state.lensBlur.manualGeometry?.handles.contains(.softStart) == true)
        Sidecar.waitForSaves()
        let again = Editor()
        await again.load(editor.url!, fallbackFolder: editor.url!.deletingLastPathComponent())
        #expect(again.state == editor.state)
        try await waitForDepth(editor)
    }

    @Test func effectsHidesTheSelectedEdit() async throws {
        let editor = try await open()
        editor.addEdit(.newBrush)
        #expect(editor.canPaint && editor.shownID != nil)
        editor.tab = .effects
        #expect(!editor.canPaint && !editor.isBrushSelected && editor.shownID == nil && editor.selectedID != nil)
        editor.addEdit(.newLinear)
        #expect(editor.tab == .adjust)
    }

    @Test func clicksMoveTheFocus() async throws {
        let editor = try await open(), size = CGSize(width: 600, height: 440)
        editor.tab = .effects
        try await waitForDepth(editor)
        guard editor.depth == .found else { return }
        editor.turnBlur(on: true)
        #expect(editor.showsFocusHint)
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: CanvasView(editor: editor).overlay { MaskHandles(editor: editor) }.frame(width: size.width, height: size.height))
        window.orderFront(nil)
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(300))
        let canvas = try #require(editor.canvas)
        #expect(window.contentView?.hitTest(CGPoint(x: 300, y: 220)) === canvas, "the focus frame lets clicks through")
        func mouse(_ type: NSEvent.EventType, _ x: Double, _ y: Double, clicks: Int = 1) throws {
            let event = try #require(NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                        windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1))
            switch type {
            case .leftMouseDown: canvas.mouseDown(with: event)
            case .leftMouseDragged: canvas.mouseDragged(with: event)
            default: canvas.mouseUp(with: event)
            }
        }
        for viewport in [Viewport(), Viewport(zoom: 1)] {
            editor.viewport = viewport
            let steps = editor.undoSteps.count
            try mouse(.leftMouseDown, 330, 260)
            try mouse(.leftMouseDragged, 331, 261)
            try mouse(.leftMouseUp, 331, 261)
            let map = CanvasMap(photo: editor.photo!.size, viewport: viewport, view: size, backing: window.backingScaleFactor), p = map.view(editor.state.lensBlur.focusPoint)
            #expect(hypot(p.x - 331, p.y - (440 - 261)) < 0.5 && editor.undoSteps.count == steps + 1 && editor.viewport == viewport)
        }
        // A drag moves the photo, not the focus.
        let before = editor.state
        try mouse(.leftMouseDown, 300, 200)
        try mouse(.leftMouseDragged, 340, 230)
        try mouse(.leftMouseUp, 340, 230)
        #expect(editor.state == before)
        // A double-click zooms and leaves the focus where it was.
        let steps = editor.undoSteps.count
        try mouse(.leftMouseDown, 200, 200)
        try mouse(.leftMouseUp, 200, 200)
        #expect(editor.state != before)
        try mouse(.leftMouseDown, 200, 200, clicks: 2)
        try mouse(.leftMouseUp, 200, 200, clicks: 2)
        #expect(editor.state == before && editor.undoSteps.count == steps)
        // Outside the photo.
        editor.viewport = Viewport()
        try mouse(.leftMouseDown, 3, 3)
        try mouse(.leftMouseUp, 3, 3)
        #expect(editor.state == before)
    }

    @Test func exportWaitsForDepth() async throws {
        let editor = try await open()
        editor.change("Blur") { $0.lensBlur = LensBlur(enabled: true, intensity: 100, focusPoint: CGPoint(x: 0.2, y: 0.2)) }
        let folder = editor.url!.deletingLastPathComponent(), early = folder.appending(path: "early.jpg"), late = folder.appending(path: "late.jpg")
        await editor.export(to: early)
        guard editor.photo!.depth.found != nil else { return }
        await editor.export(to: late)
        #expect(try Data(contentsOf: early) == Data(contentsOf: late))
        // The depth view is only for the canvas.
        editor.showsDepth = true
        await editor.export(to: late)
        #expect(try Data(contentsOf: early) == Data(contentsOf: late))
    }

    /// Until depth is ready, or without the model, Auto shows the photo unblurred and the shapes work.
    @Test func withoutDepth() throws {
        let photo = try Photo(url: Fixtures.jpeg), size = CGSize(width: 240, height: 160)
        func pixels(_ blur: LensBlur) -> [Float] {
            var s = EditDocumentState()
            s.lensBlur = blur
            return Renderer.shared.finished(photo, s, size: .preview, headroom: 1).pixels(fit: size)
        }
        let plain = pixels(LensBlur())
        #expect(pixels(LensBlur(enabled: true, intensity: 100)) == plain)
        for mode in [LensBlur.Mode.radial, .linear] {
            #expect(pixels(LensBlur(enabled: true, mode: mode, intensity: 100, manualGeometry: LensBlur.shape(mode, at: CGPoint(x: 0.5, y: 0.5)))) != plain)
        }
    }

    /// The blur is full at the shape's outer line and gone at the dashed inner one.
    @Test func handlesMatchTheBlur() throws {
        let extent = CGRect(x: 0, y: 0, width: 1200, height: 800), map = CanvasMap(photo: extent.size, viewport: Viewport(), view: CGSize(width: 700, height: 700), backing: 2)
        for (mask, mode, handles) in [
            (Mask.linearGradient(start: CGPoint(x: 0.3, y: 0.7), end: CGPoint(x: 0.6, y: 0.4), feather: 1), LensBlur.Mode.linear, [Mask.Handle.softStart, .softEnd]),
            (.radialGradient(center: CGPoint(x: 0.4, y: 0.5), radii: CGSize(width: 0.25, height: 0.15), rotation: 30, feather: 1, inverted: false), .radial, [.right, .top]),
        ] {
            let amounts = try #require(LensBlur(enabled: true, mode: mode, intensity: 50, manualGeometry: mask, falloff: 40).shapeAmounts(in: extent))
            let middle = try #require(mask.position(.center, map))
            for handle in handles {
                let edge = try #require(mask.position(handle, map))
                for (along, full) in [(1.03, true), (0.57, false)] {
                    let p = map.source(middle + (edge - middle) * along), pixel = CGRect(x: (p.x * extent.width).rounded(), y: (p.y * extent.height).rounded(), width: 1, height: 1)
                    let value = Renderer.shared.brightest(amounts.far.cropped(to: pixel))
                    #expect(full ? value > 0.99 : value < 0.01, "\(mode) \(handle) \(along): \(value)")
                }
            }
        }
    }

    @Test func onlyTheFocusedSubjectStaysSharp() async throws {
        guard let url = Fixtures.real.first(where: { $0.lastPathComponent == "IMG_20261227_102314300.jpg" }) else { return } // two birds
        let photo = try Photo(url: url)
        _ = await photo.subject.find(in: photo)
        let left = photo.subject.instance(at: CGPoint(x: 0.25, y: 0.59)), right = photo.subject.instance(at: CGPoint(x: 0.57, y: 0.56))
        #expect(left != nil && right != nil && left != right && left != -1 && right != -1)
        #expect(photo.subject.instance(at: CGPoint(x: 0.5, y: 0.1)) == nil)
    }

    /// What is kept below the blur must follow every change.
    @Test func theKeptImageFollowsChanges() async throws {
        let photo = try Photo(url: Fixtures.jpeg)
        guard await photo.depth.find(in: photo) else { return }
        var s = EditDocumentState(localEdits: Array(fourEdits.suffix(2)))
        s.lensBlur = LensBlur(enabled: true, intensity: 60)
        for change in 0..<5 {
            switch change {
            case 1: s.globalAdjustments.exposure = 0.5
            case 2: s.localEdits[0].opacity = 0.4
            case 3: s.lensBlur.focusPoint = CGPoint(x: 0.1, y: 0.9)
            case 4: s.lensBlur.falloff = 10
            default: break
            }
            let kept = Renderer.shared.finished(photo, s, size: .preview, headroom: 1, cacheBefore: LensBlur.step).pixels(fit: CGSize(width: 240, height: 160))
            let other = try Photo(url: Fixtures.jpeg)
            _ = await other.depth.find(in: other)
            let fresh = Renderer.shared.finished(other, s, size: .preview, headroom: 1).pixels(fit: CGSize(width: 240, height: 160))
            #expect(zip(kept, fresh).allSatisfy { abs($0 - $1) < 0.004 }, "\(change)")
        }
    }

    /// Whole canvas frames. Prints times, and fails only when far too slow.
    @Test(arguments: [1.0, 2]) func speed(_ scale: Double) async throws {
        guard var url = Fixtures.real.first else { return }
        if scale > 1 {
            let large = Fixtures.folder.appending(path: "large-blur.jpg"), image = try #require(CIImage(contentsOf: url, options: [.applyOrientationProperty: true]))
            try Renderer.shared.export.writeJPEGRepresentation(of: image.transformed(by: .init(scaleX: scale, y: scale)).settingProperties([:]), to: large, colorSpace: Renderer.displayP3)
            url = large
        }
        defer { if scale > 1 { try? FileManager.default.removeItem(at: url) } }
        let photo = try Photo(url: url), canvas = CGSize(width: 2560, height: 1600)
        _ = await photo.subject.find(in: photo)
        guard await photo.depth.find(in: photo) else { return }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: 2560, height: 1600, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderWrite, .shaderRead]
        descriptor.storageMode = .private
        let target = try #require(Renderer.shared.device.makeTexture(descriptor: descriptor))
        for (look, a) in [("light and colour", LayerAdjustment(exposure: 0.5, contrast: 20, temperature: 20, saturation: 20)), ("everything", .strong)] {
            for (place, viewport) in [("Fit", Viewport()), ("100%", Viewport(zoom: 1))] {
                var s = EditDocumentState(globalAdjustments: a, localEdits: fourEdits)
                for i in 0..<4 { s.localEdits[i].adjustments = a }
                s.lensBlur = LensBlur(enabled: true, intensity: 100, focusPoint: photo.subject.focus ?? CGPoint(x: 0.5, y: 0.5), highlightBoost: 20)
                func frame(_ selected: UUID?, _ dragging: Bool, _ view: Viewport) throws -> Double {
                    let t = ContinuousClock.now, buffer = try #require(Renderer.shared.queue.makeCommandBuffer())
                    let image = CanvasMetalView.compose(photo, s, viewport: view, canvas: canvas, margin: 48, headroom: 1, selected: selected, isDragging: dragging)
                    try CanvasMetalView.encode(image, size: canvas, into: buffer) { target }
                    buffer.commit()
                    buffer.waitUntilCompleted()
                    return (ContinuousClock.now - t) / .milliseconds(1)
                }
                func median(_ body: (Int) throws -> Double) rethrows -> String {
                    let first = try body(0), times = try (1...9).map(body).sorted()
                    #expect(times[4] < 150)
                    return "\(Int(first))/\(String(format: "%.1f", times[4]))"
                }
                let still = try frame(nil, false, viewport)
                let strength = try median { s.lensBlur.intensity = 60 + Double($0); return try frame(LensBlur.step, true, viewport) }
                let falloff = try median { s.lensBlur.falloff = 30 + Double($0); return try frame(LensBlur.step, true, viewport) }
                let global = try median { s.globalAdjustments.exposure = 0.3 + 0.01 * Double($0); return try frame(nil, true, viewport) }
                let last = try median { s.localEdits[3].adjustments.exposure = 0.3 + 0.01 * Double($0); return try frame(s.localEdits[3].id, true, viewport) }
                let pan = try median { frameNumber in
                    var moved = viewport
                    if moved.zoom != nil { moved.center.x = 0.4 + 0.01 * Double(frameNumber) }
                    return try frame(nil, false, moved)
                }
                print("time blur \(Int(photo.size.width * photo.size.height / 1e6)) MP, \(look), \(place), first/median: strength \(strength) falloff \(falloff) global \(global) last \(last) pan \(pan) still \(Int(still))")
            }
        }
        photo.releaseFull()
    }
}
