import AppKit
import CoreImage
import SwiftUI
import Testing
import UniformTypeIdentifiers
@testable import Photopus

/// The finished picture kept for moving around while zoomed in.
@MainActor @Suite(.serialized)
struct KeptPictureTests {
    private static func states(_ photo: Photo) -> [(String, EditDocumentState)] {
        var plain = EditDocumentState(), heavy = plain, full = plain
        plain.dynamicRange = photo.isHDR ? .hdr : .sdr
        (heavy.globalAdjustments, heavy.localEdits, heavy.dynamicRange) = (.strong, fourEdits, plain.dynamicRange)
        full = heavy
        full.lensBlur = LensBlur(enabled: true, intensity: 60, focusPoint: CGPoint(x: 0.5, y: 0.5))
        full.monochrome.enabled = true
        full.vignette = Vignette(enabled: true, intensity: 60)
        full.crop = Crop().adapted(to: 5, nil, in: photo.size)
        return [("plain", plain), ("heavy", heavy), ("everything", full)]
    }

    @Test(arguments: [Fixtures.hdr] + Fixtures.real.prefix(1)) func looksTheSame(_ url: URL) async throws {
        let photo = try Photo(url: url), canvas = CGSize(width: 300, height: 220)
        _ = await photo.subject.find(in: photo)
        _ = await photo.depth.find(in: photo)
        for (name, state) in Self.states(photo) {
            for headroom in [1.0, 2] {
                photo.releaseFinished()
                func draw(_ v: Viewport) -> [Float] { CanvasMetalView.compose(photo, state, viewport: v, canvas: canvas, margin: 48, headroom: headroom).pixels() }
                let views = [Viewport(zoom: 1), Viewport(zoom: 1.37, center: CGPoint(x: 0.4, y: 0.6)), Viewport(zoom: 4, center: CGPoint(x: 0.7, y: 0.7))]
                let fresh = views.map(draw)
                photo.keepFinished(state, headroom: headroom)
                #expect(photo.keptFinished(state, headroom: headroom) != nil)
                for (a, b) in zip(fresh, views.map(draw)) {
                    let difference = zip(a, b).map { abs($0 - $1) }.sorted()
                    // Pixels along hard edges differ, because scaling now comes after the edits and not before.
                    #expect(difference[difference.count * 99 / 100] < 0.012, "\(name) at \(headroom)")
                }
            }
        }
    }

    /// Any change must drop it at once.
    @Test func neverOutdated() async throws {
        let photo = try Photo(url: Fixtures.hdr), (_, state) = Self.states(photo)[1]
        photo.keepFinished(state, headroom: 1)
        #expect(photo.keptFinished(state, headroom: 2) == nil, "another screen brightness")
        for change in [{ $0.globalAdjustments.exposure += 0.01 }, { $0.localEdits[0].isEnabled = false }, { $0.vignette.enabled = true }, { $0.crop.rotationDegrees = 1 },
                       { $0.dynamicRange = .sdr }] as [(inout EditDocumentState) -> Void] {
            var new = state
            change(&new)
            #expect(photo.keptFinished(new, headroom: 1) == nil)
        }
        #expect(photo.keptFinished(state, headroom: 1) != nil)
        if await photo.subject.find(in: photo) { #expect(photo.keptFinished(state, headroom: 1) == nil, "the subject was found since") }
        photo.releaseFull()
        #expect(photo.keptFinished(state, headroom: 1) == nil)
    }

    /// At Fit the picture that replaces the quick one is exactly what was drawn directly before.
    @Test func theSameAtFit() async throws {
        let photo = try Photo(url: Fixtures.hdr), canvas = CGSize(width: 400, height: 300)
        _ = await photo.subject.find(in: photo)
        _ = await photo.depth.find(in: photo)
        for (name, state) in Self.states(photo) {
            func draw(_ isQuick: Bool) -> [Float] { CanvasMetalView.compose(photo, state, viewport: Viewport(), canvas: canvas, margin: 48, headroom: 1.5, isQuick: isQuick).pixels() }
            let direct = draw(false)
            #expect(photo.keptFinished(state, headroom: 1.5, isFull: false) == nil)
            photo.keepFinished(state, headroom: 1.5, isFull: false)
            let difference = zip(direct, draw(true)).map { abs($0 - $1) }.sorted()
            #expect(difference[difference.count * 99 / 100] < 0.004, "\(name)")
        }
    }

    /// Zooming in must not wait for the whole file to be decoded.
    @Test func zoomingInDoesNotDecode() throws {
        let photo = try Photo(url: Fixtures.real.first ?? Fixtures.jpeg)
        for (name, state) in Self.states(photo) {
            _ = CanvasMetalView.compose(photo, state, viewport: Viewport(zoom: 1), canvas: CGSize(width: 300, height: 200), margin: 48, headroom: 1, isQuick: true).pixels()
            #expect(!photo.hasFull(for: state), "\(name)")
        }
    }

    /// The real canvas makes it by itself, drops it after an edit, and frees it at Fit.
    @Test func theCanvasKeepsIt() async throws {
        let editor = Editor()
        await editor.load(Fixtures.hdr, editsFolder: Fixtures.folder.appending(path: UUID().uuidString))
        let window = ActiveWindow(contentRect: CGRect(x: 0, y: 0, width: 700, height: 500), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = EagerView(rootView: AnyView(CanvasView(editor: editor).frame(width: 700, height: 500)))
        window.orderFront(nil)
        defer { window.close() }
        let photo = try #require(editor.photo)
        try await Task.sleep(for: .milliseconds(200))
        let headroom = Double(window.screen?.maximumExtendedDynamicRangeColorComponentValue ?? 1)
        func isKept() async throws -> Bool {
            for _ in 0..<60 where photo.keptFinished(editor.visibleState, headroom: headroom) == nil { try await Task.sleep(for: .milliseconds(50)) }
            return photo.keptFinished(editor.visibleState, headroom: headroom) != nil
        }
        editor.viewport = Viewport(zoom: 1)
        #expect(try await isKept())
        editor.change("Exposure") { $0.globalAdjustments.exposure = 1 }
        #expect(photo.keptFinished(editor.visibleState, headroom: headroom) == nil)
        // Moving all the time must not stop it from being made.
        for i in 0..<60 { editor.viewport = Viewport(zoom: 1, center: CGPoint(x: 0.5 + Double(i % 10) / 100, y: 0.5)); try await Task.sleep(for: .milliseconds(16)) }
        #expect(try await isKept())
        editor.viewport = Viewport()
        // At the next redraw, which takes longer when other tests keep the graphics chip busy.
        for _ in 0..<60 where photo.hasFull(for: editor.visibleState) { try await Task.sleep(for: .milliseconds(50)) }
        #expect(photo.keptFinished(editor.visibleState, headroom: headroom) == nil)
        #expect(!photo.hasFull(for: editor.visibleState))
        // Slow edits get a finished picture at Fit too. Cheap ones do not need it.
        #expect(photo.keptFinished(editor.visibleState, headroom: headroom, isFull: false) == nil)
        editor.change("Blur") { $0.lensBlur = LensBlur(enabled: true, mode: .radial, intensity: 60, manualGeometry: .newRadial) }
        for _ in 0..<60 where photo.keptFinished(editor.visibleState, headroom: headroom, isFull: false) == nil { try await Task.sleep(for: .milliseconds(50)) }
        #expect(photo.keptFinished(editor.visibleState, headroom: headroom, isFull: false) != nil)
    }
}

/// Repeats the same random choices for the same start.
private struct Dice: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 { // SplitMix64
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

@MainActor @Suite(.serialized)
struct RandomUseTests {
    private static let sliders: [WritableKeyPath<LayerAdjustment, Double>] = [\.contrast, \.highlights, \.shadows, \.whites, \.blacks, \.temperature, \.tint, \.saturation, \.vibrance, \.clarity, \.sharpening,
                                                                              \.shadowGrade.saturation, \.midtoneGrade.hue, \.highlightGrade.luminance]

    /// Thousands of things a person could do, in any order.
    @Test(arguments: [1, 2, 3, 4] as [UInt64]) func nothingBreaks(_ start: UInt64) async throws {
        var dice = Dice(state: start)
        let folder = Fixtures.folder.appending(path: UUID().uuidString), url = folder.appending(path: "photo.jpg")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: start % 2 == 0 ? Fixtures.hdr : Fixtures.jpeg, to: url)
        let editor = Editor(), canvas = CGSize(width: 480, height: 320), original = try Data(contentsOf: url)
        await editor.load(url, editsFolder: folder)
        let photo = try #require(editor.photo), clean = editor.state
        func random(_ range: ClosedRange<Double>) -> Double { Double.random(in: range, using: &dice) }
        func point() -> CGPoint { CGPoint(x: random(-0.2...1.2), y: random(-0.2...1.2)) }
        let handles = [Crop.Handle(x: 1, y: 1), .init(x: -1, y: 1), .init(x: 0, y: -1), .init(x: 1, y: 0), .init(x: 0, y: 0)]

        for step in 0..<1500 {
            let map = try #require(editor.map(view: canvas, backing: 1)), id = editor.state.localEdits.randomElement(using: &dice)?.id
            switch Int.random(in: 0..<35, using: &dice) {
            case 0...5:
                let slider = Self.sliders.randomElement(using: &dice)!, target = editor.selectedID
                for _ in 0..<3 { let v = random(-100...100); editor.update { $0[adjustments: target][keyPath: slider] = slider == \.shadowGrade.saturation || slider == \.midtoneGrade.hue ? abs(v) / 100 : slider == \.sharpening ? abs(v) : v } }
                editor.commit("Slider")
            case 6: let v = random(-5...5); editor.change("Exposure") { $0.globalAdjustments.exposure = v }
            case 7...10: editor.undo()
            case 11: editor.redo()
            case 12: editor.go(toStep: Int.random(in: -1...(editor.undoSteps.count + editor.redoSteps.count + 1), using: &dice))
            case 13...14 where editor.state.localEdits.count < 6: editor.addEdit([.newLinear, .newRadial, .newBrush, .subject, .background, .sky, .water, .land, .plants, .buildings, .ground].randomElement(using: &dice)!)
            case 15: if let id { editor.deleteEdit(id) }
            case 16: if let id { editor.duplicateEdit(id) }
            case 17: if let id { editor.moveEdit(id, by: Bool.random(using: &dice) ? 1 : -1) }
            case 18: if let id { editor.toggleEdit(id) }
            case 19: editor.selection = Bool.random(using: &dice) ? id : UUID() // may name an edit that is gone
            case 20: editor.tab = [.adjust, .effects, .crop].randomElement(using: &dice)!
            case 21...22:
                if editor.canPaint {
                    editor.beginStroke(at: point().scaled(to: canvas), erases: Bool.random(using: &dice), map)
                    for _ in 0..<4 { editor.extendStroke(to: point().scaled(to: canvas), map) }
                    if Bool.random(using: &dice) { editor.undo() }
                    editor.endStroke()
                }
            case 23: editor.turnCrop(to: random(-45...45)); editor.commit("Straighten")
            case 24: editor.chooseAspect([nil, "original", "1:1", "4:5", "16:9", "9:16"].randomElement(using: &dice)!)
            case 25: editor.dragCrop(handles.randomElement(using: &dice)!, from: editor.state.crop, by: CGSize(width: random(-3000...3000), height: random(-3000...3000)), keepsShape: Bool.random(using: &dice)); editor.commit("Crop")
            case 26: Bool.random(using: &dice) ? editor.cancelCrop() : editor.finishCrop()
            case 34: if let row = editor.historyRows.randomElement(using: &dice) { editor.remove(row) }
            case 27: editor.turnBlur(on: Bool.random(using: &dice))
            case 28: editor.setBlurMode([.auto, .radial, .linear].randomElement(using: &dice)!)
            case 29: editor.setFocus(point())
            case 30: editor.turnMonochrome(on: Bool.random(using: &dice)); editor.chooseStyle([.clean, .noir, .tonal, .silver, .sepia].randomElement(using: &dice)!)
            case 31: editor.turnVignette(on: Bool.random(using: &dice)); editor.moveVignette(to: point().scaled(to: canvas), map); editor.commit("Vignette")
            case 32: editor.showsOriginal.toggle(); editor.viewport = Viewport(zoom: random(0.2...8), center: CGPoint(x: random(0...1), y: random(0...1)))
            case 33 where step % 10 == 0: editor.revert()
            case 33 where step % 3 == 0: editor.applyAuto(AutoFacts(dark: random(-9...0), middle: random(-5...3), hasPerson: Bool.random(using: &dice), subjects: 1, subjectShare: random(0...1), subjectDepth: 0.5, focus: point(),
                                                                                  sky: random(0...0.5), water: random(0...0.5), nature: random(0...1), skyBlue: random(-1...1)))
            default: editor.resetAfterDoubleClick("Slider") { $0.globalAdjustments.contrast = 0 }
            }
            #expect(editor.state.crop == editor.state.crop.checked(in: photo.size), "step \(step): the crop left the photo")
            if step % 25 == 0 {
                let pixels = CanvasMetalView.compose(photo, editor.visibleState, viewport: editor.viewport, canvas: canvas, margin: 24, headroom: 2, selected: editor.selectedID, maskOpacity: 1,
                                                     isDragging: step % 50 == 0, whole: editor.showsWholePhoto ? editor.map(view: canvas, backing: 1) : nil).pixels()
                let isFine = pixels.allSatisfy { $0.isFinite && $0 >= 0 && $0 <= 2.01 }
                try #require(isFine, "step \(step) with start \(start) draws bad pixels")
            }
            if step % 250 == 249 {
                let saved = editor.state, again = Editor()
                Sidecar.waitForSaves()
                await again.load(url, editsFolder: folder)
                #expect(again.state == saved && again.notice == nil, "step \(step)")
                let out = folder.appending(path: "out.jpg")
                await editor.export(to: out, ExportSettings(size: .custom, customEdge: 400))
                #expect(editor.notice == nil)
            }
        }
        // All the way back, and all the way forward again.
        editor.showsOriginal = false
        let end = editor.state
        var count = 0
        while !editor.undoSteps.isEmpty { editor.undo(); count += 1 }
        #expect(editor.state == clean)
        for _ in 0..<count { editor.redo() }
        #expect(editor.state == end)
        Sidecar.waitForSaves()
        #expect(try Data(contentsOf: url) == original)
    }
}

private extension CGPoint {
    func scaled(to size: CGSize) -> CGPoint { CGPoint(x: x * size.width, y: y * size.height) }
}

struct UnusualPhotoTests {
    private static func make(_ name: String, _ type: UTType, frames: Int = 1, width: Int, height: Int, space: CGColorSpace, bits: Int = 8, alpha: CGImageAlphaInfo) -> URL {
        let url = Fixtures.folder.appending(path: name), to = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, frames, nil)!
        for _ in 0..<frames {
            let c = CGContext(data: nil, width: width, height: height, bitsPerComponent: bits, bytesPerRow: 0, space: space, bitmapInfo: alpha.rawValue | (bits == 16 ? CGBitmapInfo.byteOrder16Little.rawValue : 0))!
            c.setFillColor(gray: 0.5, alpha: 1)
            c.fill(CGRect(x: 0, y: 0, width: (width + 1) / 2, height: height)) // the other half stays empty
            CGImageDestinationAddImage(to, c.makeImage()!, nil)
        }
        precondition(CGImageDestinationFinalize(to))
        return url
    }
    private static let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
    private static let files: [URL] = [
        make("tiny.png", .png, width: 1, height: 1, space: rgb, alpha: .premultipliedLast),
        make("small.jpg", .jpeg, width: 5, height: 3, space: rgb, alpha: .noneSkipLast),
        make("wide.jpg", .jpeg, width: 20000, height: 60, space: rgb, alpha: .noneSkipLast),
        make("tall.png", .png, width: 40, height: 9000, space: rgb, alpha: .noneSkipLast),
        make("grey.jpg", .jpeg, width: 400, height: 300, space: CGColorSpace(name: CGColorSpace.genericGrayGamma2_2)!, alpha: .none),
        make("cmyk.tiff", .tiff, width: 400, height: 300, space: CGColorSpace(name: CGColorSpace.genericCMYK)!, alpha: .none),
        make("cmyk.jpg", .jpeg, width: 400, height: 300, space: CGColorSpace(name: CGColorSpace.genericCMYK)!, alpha: .none),
        make("clear.png", .png, width: 400, height: 300, space: rgb, alpha: .premultipliedLast),
        make("moving.gif", .gif, frames: 3, width: 200, height: 150, space: rgb, alpha: .premultipliedLast),
        make("deep.tiff", .tiff, width: 400, height: 300, space: rgb, bits: 16, alpha: .noneSkipLast),
    ]

    @Test(arguments: files) @MainActor func opensAndExports(_ url: URL) async throws {
        let photo = try Photo(url: url), out = Fixtures.folder.appending(path: UUID().uuidString + ".jpg")
        var state = EditDocumentState(globalAdjustments: .strong, localEdits: [LocalEdit(name: "s", mask: .subject, adjustments: .strong), LocalEdit(name: "r", mask: .newRadial, adjustments: .strong)])
        state.vignette = Vignette(enabled: true, intensity: -50)
        state.lensBlur = LensBlur(enabled: true, intensity: 50)
        _ = await photo.subject.find(in: photo)
        _ = await photo.depth.find(in: photo)
        for s in [EditDocumentState(), state] {
            for zoom in [nil, 1, 16] as [CGFloat?] {
                let pixels = CanvasMetalView.compose(photo, s, viewport: Viewport(zoom: zoom), canvas: CGSize(width: 300, height: 200), margin: 24, headroom: 1).pixels()
                let isFine = pixels.allSatisfy { $0.isFinite && $0 >= 0 && $0 <= 1.002 }
                #expect(isFine, "zoom \(zoom ?? 0)")
            }
            try Renderer.shared.write(photo, s, ExportSettings(), to: out)
            #expect(try #require(CIImage(contentsOf: out)).extent.size == photo.size)
        }
        // Unedited, the painted half is the grey it was.
        if photo.size.width >= 200, url.lastPathComponent != "cmyk.jpg", url.lastPathComponent != "cmyk.tiff" {
            let grey = photo.proxy(for: .init()).image.pixel(0.2, 0.5)
            #expect(abs(grey[1] - 0.214) < 0.03, "\(grey)")
        }
    }

    @Test func emptyAndCutOffFiles() throws {
        let empty = Fixtures.folder.appending(path: "empty.jpg"), cut = Fixtures.folder.appending(path: "cut.jpg"), wrong = Fixtures.folder.appending(path: "really a png.jpg")
        try Data().write(to: empty)
        try Data(contentsOf: Fixtures.jpeg).prefix(300).write(to: cut)
        try Data(contentsOf: Self.files[7]).write(to: wrong)
        #expect(throws: PhotoError.damaged) { try Photo(url: empty) }
        #expect(throws: PhotoError.damaged) { try Photo(url: cut) }
        #expect(try Photo(url: wrong).size == CGSize(width: 400, height: 300), "the name may be wrong")
    }
}
