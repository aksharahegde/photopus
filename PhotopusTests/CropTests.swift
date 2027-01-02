import AppKit
import CoreImage
import SwiftUI
import Testing
@testable import Photopus

struct CropMathsTests {
    private let photos = [CGSize(width: 4000, height: 3000), CGSize(width: 900, height: 2000), CGSize(width: 50, height: 40)]

    @Test func nothingLeavesThePhoto() {
        var random = SystemRandomNumberGenerator()
        func r(_ range: ClosedRange<Double>) -> Double { .random(in: range, using: &random) }
        let presets = [nil, "original", "flipped", "1:1", "4:5", "3:2", "4:3", "16:9", "9:16"]
        for photo in photos {
            for _ in 0..<300 {
                var crop = Crop()
                for step in 0..<12 {
                    let old = crop
                    switch step % 3 {
                    case 0: crop = crop.adapted(to: r(-45...45), crop.aspectRatioPreset, in: photo)
                    case 1: crop = crop.adapted(to: crop.rotationDegrees, presets.randomElement()!, in: photo)
                    default:
                        crop = crop.dragged((Crop.Handle.all + [.move]).randomElement()!, by: CGSize(width: r(-1...1) * photo.width, height: r(-1...1) * photo.height), ratio: Crop.ratio(crop.aspectRatioPreset, photo), in: photo)
                    }
                    let rect = crop.rect(in: photo)
                    #expect(Crop.contains(rect, crop.rotationDegrees, photo, tolerance: 1e-3), "\(photo) \(old) \(crop)")
                    #expect(crop.checked(in: photo) == crop || min(rect.width, rect.height) < 1)
                    if let ratio = Crop.ratio(crop.aspectRatioPreset, photo) { #expect(abs(rect.width / rect.height / ratio - 1) < 1e-6) }
                }
            }
        }
    }

    @Test func dragging() {
        let photo = CGSize(width: 4000, height: 3000)
        let small = Crop(normalizedRect: CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5))
        func drag(_ x: Int, _ y: Int, _ dx: Double, _ dy: Double, ratio: CGFloat? = nil) -> CGRect { small.dragged(.init(x: x, y: y), by: CGSize(width: dx, height: dy), ratio: ratio, in: photo).rect(in: photo) }
        #expect(drag(1, 0, 200, 500) == CGRect(x: 1000, y: 750, width: 2200, height: 1500))
        #expect(drag(-1, 1, -100, 100) == CGRect(x: 900, y: 750, width: 2100, height: 1600))
        // Past one side, the other direction still follows.
        #expect(drag(0, 0, 5000, 100) == CGRect(x: 2000, y: 850, width: 2000, height: 1500))
        #expect(drag(1, 1, 5000, 100) == CGRect(x: 1000, y: 750, width: 3000, height: 1600))
        // Never smaller than 64 pixels, never inside out.
        #expect(drag(1, 1, -9000, -9000) == CGRect(x: 1000, y: 750, width: 64, height: 64))
        #expect(drag(-1, -1, 9000, 9000, ratio: 2) == CGRect(x: 2872, y: 2186, width: 128, height: 64))
        // With a ratio, a side grows both ways around its middle.
        #expect(drag(1, 0, 400, 0, ratio: 4 / 3) == CGRect(x: 1000, y: 600, width: 2400, height: 1800))
    }

    @Test func badCropsBecomeTheWholePhoto() {
        let photo = CGSize(width: 4000, height: 3000)
        for (rect, angle) in [(CGRect(x: 0, y: 0, width: 0, height: 1), 0.0), (CGRect(x: 0.5, y: 0, width: 0.8, height: 1), 0), (CGRect(x: 0, y: 0, width: 1, height: 1), 10), (CGRect(x: 0.4, y: 0.4, width: 0.1, height: 0.1), 90), (CGRect(x: 0, y: 0, width: 0.00001, height: 1), 0), (CGRect(x: CGFloat.nan, y: 0, width: 1, height: 1), 0)] {
            #expect(Crop(normalizedRect: rect, rotationDegrees: angle).checked(in: photo) == Crop())
        }
        #expect(Crop.ratio("0:3", photo) == nil && Crop.ratio("junk", photo) == nil)
    }
}

private let turnedCrop = Crop(normalizedRect: CGRect(x: 0.2, y: 0.25, width: 0.5, height: 0.45), rotationDegrees: 7)

struct CropRenderTests {
    private func photo(_ image: CIImage) throws -> Photo {
        let url = Fixtures.folder.appending(path: "\(UUID()).png")
        try Renderer.shared.export.writePNGRepresentation(of: image, to: url, format: .RGBA16, colorSpace: Renderer.displayP3)
        return try Photo(url: url)
    }

    /// Alpha has to be 1 to the very edge, at the largest crop for each angle.
    @Test func noEmptyPixels() throws {
        let photo = try photo(Fixtures.color(0.5, 0.5, 0.5).cropped(to: CGRect(x: 0, y: 0, width: 3001, height: 1777)))
        for degrees in [-45.0, -20, -1.4, 0.1, 3, 33, 45] {
            var s = EditDocumentState()
            s.crop = Crop().adapted(to: degrees, nil, in: photo.size)
            let export = Renderer.shared.finished(photo, s, size: .full, headroom: 1)
            #expect(export.extent == CGRect(origin: .zero, size: s.crop.pixels(in: photo.size).size))
            let preview = Renderer.shared.finished(photo, s, size: .preview, headroom: 1)
            // Colour is multiplied by alpha, so a half-transparent pixel is also a darker one.
            for (name, image) in [("export", export), ("preview", preview.cropped(to: CGRect(x: 0, y: 0, width: floor(preview.extent.width), height: floor(preview.extent.height))))] {
                let least = image.pixels().min()!
                #expect(abs(least - 0.5) < 0.003, "\(degrees) \(name) \(image.extent)")
            }
        }
    }

    @Test func aPlainCropKeepsEveryPixel() throws {
        let photo = try Photo(url: Fixtures.jpeg)
        var s = EditDocumentState()
        s.crop.normalizedRect = CGRect(x: 0.1003, y: 0.2507, width: 0.31, height: 0.402)
        let r = s.crop.pixels(in: photo.size), cropped = Renderer.shared.finished(photo, s, size: .full, headroom: 1)
        #expect(cropped.extent.size == r.size && r.minX == 301 && r.width == 930)
        s.crop = Crop()
        let same = Renderer.shared.finished(photo, s, size: .full, headroom: 1).cropped(to: r).pixels() == cropped.pixels()
        #expect(same)
    }

    /// The picture, the masks, and everything drawn over it have to agree on where things are.
    @Test(arguments: [turnedCrop, Crop(normalizedRect: CGRect(x: 0.4, y: 0.3, width: 0.55, height: 0.6)), Crop().adapted(to: -30, "1:1", in: CGSize(width: 3000, height: 2000))])
    @MainActor func thingsStayInPlace(_ crop: Crop) throws {
        let size = CGSize(width: 3000, height: 2000), spot = CGPoint(x: 0.55, y: 0.5), center = CGPoint(x: spot.x * 3000, y: spot.y * 2000)
        let photo = try photo(Fixtures.color(1, 1, 1).cropped(to: CGRect(x: center.x - 15, y: center.y - 15, width: 30, height: 30)).composited(over: Fixtures.color(0, 0, 0)).cropped(to: CGRect(origin: .zero, size: size)))
        var s = EditDocumentState()
        s.crop = crop
        let bright = LocalEdit(name: "m", mask: .radialGradient(center: spot, radii: CGSize(width: 0.02, height: 0.02), rotation: 0, feather: 0, inverted: false))
        s.localEdits = [bright]
        let view = CGSize(width: 900, height: 700)
        for viewport in [Viewport(), Viewport(zoom: 1), Viewport(zoom: 3)] {
            let map = CanvasMap(photo: size, viewport: viewport, view: view, backing: 2, crop: crop), p = map.view(spot)
            #expect(abs(map.source(p).x - spot.x) < 1e-9)
            guard CGRect(origin: .zero, size: view).insetBy(dx: 60, dy: 60).contains(p) else { continue }
            for shows in [0.0, 1] {
                // Only around where it should be. Rows start at the top, like the view.
                let left = (p.x * 2).rounded() - 120, top = (p.y * 2).rounded() - 120
                let image = CanvasMetalView.compose(photo, s, viewport: viewport, canvas: CGSize(width: 1800, height: 1400), margin: 48, headroom: 1, selected: bright.id, maskOpacity: shows)
                    .cropped(to: CGRect(x: left, y: 1400 - top - 240, width: 240, height: 240)).pixels()
                // The middle of all white pixels, or of the red ones for the mask.
                var x = 0.0, y = 0.0, n = 0.0
                for i in 0..<240 * 240 {
                    let isIn = shows == 0 ? image[i * 4 + 1] > 0.5 : image[i * 4] - image[i * 4 + 1] > 0.2
                    if isIn { x += left + Double(i % 240) + 0.5; y += top + Double(i / 240) + 0.5; n += 1 }
                }
                #expect(n > 20 && hypot(x / n / 2 - p.x, y / n / 2 - p.y) < 0.8, "\(viewport) \(shows): \(n) \(x / n / 2),\(y / n / 2) for \(p)")
            }
        }
    }

    /// The Crop tab's picture has to sit under its frame.
    @Test @MainActor func theCropTabMatchesItsFrame() async throws {
        let editor = Editor()
        await editor.load(Fixtures.jpeg, editsFolder: Fixtures.folder)
        editor.change("c") { $0.crop = turnedCrop }
        let view = CGSize(width: 900, height: 700), canvas = CGSize(width: 1800, height: 1400), plain = CanvasMetalView.compose(editor.photo, editor.visibleState, viewport: Viewport(), canvas: canvas, margin: 48, headroom: 1)
        let before = try #require(editor.map(view: view, backing: 2)), spot = CGPoint(x: 0.4, y: 0.5)
        editor.tab = .crop
        for progress in [0.0001, 1] {
            editor.cropProgress = progress
            let map = try #require(editor.map(view: view, backing: 2)), frame = CropFrame.frame(editor.state.crop, map)
            let image = CanvasMetalView.compose(editor.photo, editor.visibleState, viewport: Viewport(), canvas: canvas, margin: 48, headroom: 1, whole: map)
            // Easing starts exactly where the photo was.
            if progress < 0.5 { #expect(abs(frame.minX - before.frame.minX) < 0.5 && abs(frame.maxY - before.frame.maxY) < 0.5 && hypot(map.view(spot).x - before.view(spot).x, map.view(spot).y - before.view(spot).y) < 0.5) }
            // `pixels` has its first row at the top, like the view.
            func inside(_ i: CIImage, _ f: CGRect) -> [Float] { i.cropped(to: CGRect(x: f.minX * 2, y: 1400 - f.maxY * 2, width: f.width * 2, height: f.height * 2).integral).atOrigin.pixels(fit: CGSize(width: 45, height: 30)) }
            let errors = zip(inside(plain, before.frame), inside(image, frame)).map { abs($0 - $1) }.sorted()
            #expect(errors[errors.count * 95 / 100] < 0.03, "\(errors.last!)")
        }
    }

    @Test func turningKeepsDetail() throws {
        for url in Fixtures.real.filter({ $0.pathExtension == "jpg" }).prefix(4) {
            let photo = try Photo(url: url)
            func detail(_ degrees: Double) -> Double {
                var s = EditDocumentState()
                s.crop = Crop(normalizedRect: CGRect(x: 0.4, y: 0.4, width: 0.2, height: 0.2), rotationDegrees: degrees)
                let image = Renderer.shared.finished(photo, s, size: .full, headroom: 1), w = Int(image.extent.width), p = image.pixels()
                return (0..<(p.count / 4 - w - 1)).reduce(0) { sum, i in
                    func g(_ i: Int) -> Double { pow(Double(max(p[i * 4 + 1], 0)), 1 / 2.2) }
                    return i % w == w - 1 ? sum : sum + pow(g(i) - g(i + 1), 2) + pow(g(i) - g(i + w), 2)
                }
            }
            let kept = detail(1.4) / detail(0)
            print("value detail kept \(url.lastPathComponent): \(kept)")
            #expect(kept > 0.8)
        }
    }
}

@MainActor @Suite(.serialized)
struct CropEditingTests {
    private func open() async throws -> Editor {
        let folder = Fixtures.folder.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: "scene.jpg")
        try FileManager.default.copyItem(at: Fixtures.jpeg, to: url)
        let editor = Editor()
        await editor.load(url, editsFolder: folder)
        return editor
    }

    @Test func turningBackRestoresTheCrop() async throws {
        let editor = try await open()
        editor.dragCrop(.init(x: 1, y: 1), from: Crop(), by: CGSize(width: -150, height: -80))
        editor.commit("Crop")
        let placed = editor.state.crop
        for angle in [5.0, 20, -45, 3, 0] {
            editor.turnCrop(to: angle)
            editor.commit("Straighten")
        }
        #expect(editor.state.crop.isSame(as: placed))
        // Trying ratios does not shrink it either.
        editor.resetCrop()
        for row in ["1:1", "16:9", "4:5", "9:16", "original"] { editor.chooseAspect(row); #expect(editor.isAspect(row)) }
        #expect(abs(editor.state.crop.normalizedRect.width - 1) < 1e-9 && abs(editor.state.crop.normalizedRect.height - 1) < 1e-9)
        editor.setAspect(Crop.flipped(editor.state.crop.aspectRatioPreset))
        #expect(editor.isAspect("original") && editor.visibleSize.height > editor.visibleSize.width)
        editor.chooseAspect(nil)
        #expect(editor.isAspect(nil) && !editor.isAspect("original") && !editor.canFlipAspect)
        #expect(editor.visibleSize.height > editor.visibleSize.width, "Freeform keeps the frame")
    }

    @Test func theTabKeepsOrRestoresTheCrop() async throws {
        let editor = try await open()
        editor.tab = .effects
        editor.viewport = Viewport(zoom: 2)
        editor.tab = .crop
        #expect(editor.showsWholePhoto && editor.visibleState.crop == Crop())
        editor.finishCrop()
        #expect(editor.tab == .effects && editor.viewport.zoom == 2 && !editor.showsWholePhoto, "nothing changed, so the zoom returns")
        editor.tab = .crop
        editor.chooseAspect("1:1")
        editor.turnCrop(to: 4) // still dragging
        editor.finishCrop()
        #expect(editor.state.crop.rotationDegrees == 4 && editor.viewport.zoom == nil && editor.undoSteps.count == 2 && !editor.isDragging)
        let kept = editor.state.crop
        editor.tab = .crop
        editor.resetCrop()
        editor.cancelCrop()
        #expect(editor.state.crop == kept && editor.tab == .effects)
        editor.undo()
        #expect(editor.state.crop == Crop(), "even Esc can be undone")
        Sidecar.waitForSaves()
        editor.redo()
        editor.showsOriginal = true
        #expect(editor.visibleState.crop == kept, "the original keeps the crop")
        Sidecar.waitForSaves()
        let again = Editor()
        await again.load(editor.url!, editsFolder: editor.url!.deletingLastPathComponent())
        #expect(again.state == editor.state)
    }

    /// Phase 40: the original keeps the crop, and the Crop tab turns Before & After off.
    @Test func beforeAndAfterKeepsTheCrop() async throws {
        let editor = try await open()
        editor.change("Crop") { $0.crop.normalizedRect = CGRect(x: 0.1, y: 0.1, width: 0.5, height: 0.5); $0.globalAdjustments.exposure = 1 }
        #expect(editor.originalState.crop == editor.state.crop && editor.originalState.globalAdjustments.exposure == 0)
        editor.split = 0.5
        editor.tab = .crop
        #expect(editor.split == nil)
    }

    @Test func damagedCropOpens() async throws {
        let editor = try await open()
        editor.change("c") { $0.crop.normalizedRect = CGRect(x: 3, y: 0, width: -1, height: 0) }
        Sidecar.waitForSaves()
        let again = Editor()
        await again.load(editor.url!, editsFolder: editor.url!.deletingLastPathComponent())
        #expect(again.state.crop == Crop() && again.photo != nil && again.notice == nil)
    }

    /// Real mouse events on the real views.
    @Test func theMouse() async throws {
        let editor = try await open(), size = CGSize(width: 600, height: 440)
        let window = ActiveWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = EagerView(rootView: AnyView(CanvasView(editor: editor).overlay { MaskHandles(editor: editor) }.frame(width: size.width, height: size.height)))
        window.orderFront(nil)
        defer { window.close() }
        editor.tab = .crop
        for _ in 0..<100 where editor.cropProgress < 1 { try await Task.sleep(for: .milliseconds(20)) }
        #expect(editor.cropProgress == 1)
        try await Task.sleep(for: .milliseconds(200))
        func drag(_ a: CGPoint, _ b: CGPoint) async throws {
            for (type, p) in [(NSEvent.EventType.leftMouseDown, a), (.leftMouseDragged, (a + b) * 0.5), (.leftMouseDragged, b), (.leftMouseUp, b)] {
                NSApp.postEvent(try #require(NSEvent.mouseEvent(with: type, location: CGPoint(x: p.x, y: size.height - p.y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)), atStart: false)
                try await Task.sleep(for: .milliseconds(40))
            }
        }
        func frame() throws -> CGRect {
            let map = try #require(editor.map(view: size, backing: window.backingScaleFactor))
            return CropFrame.frame(editor.state.crop, map)
        }
        let full = try frame()
        try await drag(CGPoint(x: full.maxX, y: full.maxY), CGPoint(x: full.maxX - 100, y: full.maxY - 60))
        let resized = try frame()
        #expect(abs(resized.maxX - full.maxX + 100) < 1.5 && abs(resized.maxY - full.maxY + 60) < 1.5 && abs(resized.minX - full.minX) < 0.5, "\(full) \(resized)")
        #expect(editor.undoSteps.map(\.name) == ["Crop"])
        try await drag(CGPoint(x: resized.midX, y: resized.midY), CGPoint(x: resized.midX + 30, y: resized.midY + 20))
        let moved = try frame()
        #expect(abs(moved.minX - resized.minX - 30) < 1.5 && abs(moved.minY - resized.minY - 20) < 1.5 && abs(moved.width - resized.width) < 0.5)
        // Outside, clockwise around the frame's middle.
        try await drag(CGPoint(x: moved.maxX + 30, y: moved.midY), CGPoint(x: moved.maxX + 30, y: moved.midY + 40))
        #expect(editor.state.crop.rotationDegrees < -5 && editor.undoSteps.map(\.name) == ["Crop", "Crop", "Straighten"], "\(editor.state.crop)")
        let key = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
        NSApp.postEvent(key, atStart: false)
        for _ in 0..<50 where editor.tab == .crop { try await Task.sleep(for: .milliseconds(20)) }
        #expect(editor.tab == .adjust)
    }
}

private extension CIImage {
    var atOrigin: CIImage { transformed(by: .init(translationX: -extent.minX, y: -extent.minY)) }
}
