import CoreImage
import Testing
@testable import Photopus

private func close(_ a: Float, _ b: Double, _ limit: Double = 0.004) -> Bool { abs(Double(a) - b) < limit }

struct EffectsRenderTests {
    private let rect = CGRect(x: 0, y: 0, width: 600, height: 400)
    private func grey(_ v: Double) -> CIImage { Fixtures.color(v, v, v).cropped(to: rect) }

    @Test func blackAndWhite() {
        let photo = Fixtures.scene(width: 600, height: 400, highlight: 3)
        for style in [Monochrome.Preset.clean, .noir, .tonal, .silver, .sepia] {
            var m = Monochrome()
            m.choose(style)
            m.enabled = true
            #expect(m.shown == style)
            let isGrey = { (p: [Float]) in stride(from: 0, to: p.count, by: 4).allSatisfy { abs(p[$0] - p[$0 + 1]) < 0.002 && abs(p[$0] - p[$0 + 2]) < 0.002 } }
            let pixels = RenderGraph.monochrome(photo, m).pixels()
            #expect(isGrey(pixels) == (m.tintIntensity == 0) && pixels.allSatisfy(\.isFinite), "\(style)")
        }
        let clean = RenderGraph.monochrome(photo, Monochrome(enabled: true)), before = photo.pixel(0.55, 0.2), after = clean.pixel(0.55, 0.2)
        #expect(close(after[0], Double(0.2290 * before[0] + 0.6917 * before[1] + 0.0793 * before[2])))
        #expect(close(clean.pixel(0.8, 0.7)[0], 3, 0.02), "highlights stay above white")
        #expect(RenderGraph.monochrome(photo, Monochrome()) === photo)
        // A mix below zero ends at black.
        let dark = RenderGraph.output(RenderGraph.monochrome(photo, Monochrome(enabled: true, redWeight: -1, greenWeight: -1, blueWeight: 0, contrast: 40)), target: 1, peak: .init(highest: 1)).pixels()
        #expect(dark.enumerated().allSatisfy { $0.offset % 4 == 3 || $0.element == 0 })
    }

    @Test func vignettes() {
        let image = grey(0.4)
        #expect(RenderGraph.vignette(image, Vignette(enabled: true), rect) === image)
        #expect(RenderGraph.vignette(image, Vignette(intensity: -50), rect) === image)
        for strength in [-100.0, 100] {
            var v = Vignette(enabled: true, intensity: strength)
            let drawn = RenderGraph.vignette(image, v, rect)
            #expect(close(drawn.pixel(0.5, 0.5)[0], 0.4), "the middle stays")
            let corners = [drawn.pixel(0.01, 0.01), drawn.pixel(0.98, 0.98), drawn.pixel(0.01, 0.98)].map { $0[0] }
            #expect((corners.max()! - corners.min()!) / corners[0] < 0.03 && (corners[0] < 0.4) == (strength < 0))
            v.centerOffset = CGPoint(x: 0.4, y: 0.4)
            let moved = RenderGraph.vignette(image, v, rect)
            #expect(close(moved.pixel(0.9, 0.9)[0], 0.4) && abs(moved.pixel(0.02, 0.02)[0] - 0.4) >= abs(corners[0] - 0.4) * 0.99)
        }
        // Softness 0 is an edge, not a division by zero.
        #expect(RenderGraph.vignette(image, Vignette(enabled: true, intensity: -100, falloff: 0), rect).pixels().allSatisfy { $0.isFinite })
    }

    /// A brightness between two 8-bit levels must survive on average, or skies get rings.
    @Test func exportNoiseIsHalfALevel() {
        for value in [0.02, 0.18, 0.7] {
            let level = { (v: Float) in 255 * (1.055 * pow(Double(v), 1 / 2.4) - 0.055) }
            let pixels = Kernels.dither(grey(value)).pixels(), levels = stride(from: 0, to: pixels.count, by: 4).map { level(pixels[$0]) - level(Float(value)) }
            #expect(abs(levels.reduce(0, +) / Double(levels.count)) < 0.02 && levels.allSatisfy { abs($0) < 0.65 } && levels.contains { $0 > 0.4 }, "\(value)")
        }
    }

    @Test func theVignetteFollowsTheCrop() throws {
        let url = Fixtures.folder.appending(path: "\(UUID()).png")
        try Renderer.shared.export.writePNGRepresentation(of: Fixtures.color(0.4, 0.4, 0.4).cropped(to: CGRect(x: 0, y: 0, width: 3000, height: 2000)), to: url, format: .RGBA16, colorSpace: Renderer.displayP3)
        let photo = try Photo(url: url)
        for crop in [Crop(normalizedRect: CGRect(x: 0.6, y: 0.1, width: 0.3, height: 0.5)), Crop(normalizedRect: CGRect(x: 0.5, y: 0.3, width: 0.3, height: 0.3), rotationDegrees: 12)] {
            var s = EditDocumentState()
            (s.crop, s.vignette) = (crop, Vignette(enabled: true, intensity: -80))
            for size in [Photo.RenderSize.preview, .full] {
                let image = Renderer.shared.finished(photo, s, size: size, headroom: 1)
                let corners = [(0.02, 0.02), (0.97, 0.02), (0.02, 0.97), (0.97, 0.97)].map { image.pixel($0.0, $0.1)[0] }
                #expect(close(image.pixel(0.5, 0.5)[0], 0.4) && corners.max()! < 0.2 && corners.max()! - corners.min()! < 0.01, "\(corners)")
            }
        }
    }

    /// Lightening the edge must not dim the middle, and nothing may pass the target.
    @Test func brightnessStaysInRange() throws {
        let photo = try Photo(url: Fixtures.hdr)
        var s = EditDocumentState()
        s.dynamicRange = .hdr
        s.vignette = Vignette(enabled: true, intensity: 100, radius: 20, centerOffset: CGPoint(x: -0.3, y: -0.3))
        s.monochrome = Monochrome(enabled: true, redWeight: 1.5, greenWeight: 1, blueWeight: 0.5, contrast: 60)
        for crop in [Crop(), turned] {
            s.crop = crop
            for headroom in [1.0, 2.5] {
                let values = Renderer.shared.finished(photo, s, size: .preview, headroom: headroom).pixels()
                let inRange = values.allSatisfy { $0.isFinite && $0 >= 0 && $0 <= Float(headroom) + 0.002 }
                #expect(inRange)
            }
        }
        let plain = try Photo(url: Fixtures.jpeg)
        var v = EditDocumentState()
        let before = Renderer.shared.finished(plain, v, size: .preview, headroom: 1).pixel(0.5, 0.5)
        v.vignette = Vignette(enabled: true, intensity: 100, radius: 60)
        let after = Renderer.shared.finished(plain, v, size: .preview, headroom: 1).pixel(0.5, 0.5)
        #expect(zip(before, after).allSatisfy { abs($0 - $1) < 0.003 })
    }

    private var turned: Crop { Crop(normalizedRect: CGRect(x: 0.15, y: 0.2, width: 0.6, height: 0.55), rotationDegrees: -6) }

    /// Every effect in the PRD at once.
    @Test(arguments: [Fixtures.hdr] + Fixtures.real.prefix(3) + Fixtures.real.filter { $0.pathExtension == "nef" }, [DynamicRange.sdr, .hdr])
    func everythingMatchesTheExport(_ url: URL, _ range: DynamicRange) async throws {
        let photo = try Photo(url: url)
        _ = await photo.subject.find(in: photo)
        _ = await photo.depth.find(in: photo)
        var s = EditDocumentState(globalAdjustments: .init(exposure: 0.3, contrast: 20, clarity: 20), localEdits: fourEdits)
        s.dynamicRange = range
        s.localEdits.append(LocalEdit(name: "b", mask: .brush(strokes: [BrushStroke(points: [CGPoint(x: 0.3, y: 0.4), CGPoint(x: 0.6, y: 0.5)], size: 0.1, hardness: 0.5, opacity: 1)]), adjustments: .init(exposure: 1)))
        s.lensBlur = LensBlur(enabled: true, intensity: 40, focusPoint: photo.subject.focus ?? CGPoint(x: 0.5, y: 0.5))
        s.monochrome.choose(.sepia)
        s.monochrome.enabled = true
        s.crop = turned
        s.vignette = Vignette(enabled: true, intensity: -60)
        let headroom = range == .hdr ? 2.0 : 1
        let preview = Renderer.shared.finished(photo, s, size: .preview, headroom: headroom), export = Renderer.shared.finished(photo, s, size: .full, headroom: headroom)
        #expect(export.extent.size == s.crop.pixels(in: photo.size).size)
        let size = photo.size.width > photo.size.height ? CGSize(width: 240, height: 160) : CGSize(width: 160, height: 240)
        let errors = zip(preview.pixels(fit: size), export.shrunk(to: preview.extent).pixels(fit: size)).map { abs(pow(max($0, 0), 1 / 2.2) - pow(max($1, 0), 1 / 2.2)) }.sorted()
        let mean = errors.reduce(0, +) / Float(errors.count), p99 = errors[errors.count * 99 / 100]
        print("value everything \(range) \(url.lastPathComponent): mean \(mean), 99% \(p99)")
        #expect(mean < 0.005 && p99 < 0.025)
    }

    /// The blur is slow, so nothing after it may start it again.
    @Test func laterEffectsKeepTheBlur() throws {
        let photo = try Photo(url: Fixtures.jpeg)
        var s = EditDocumentState(), made = 0
        s.lensBlur = LensBlur(enabled: true, mode: .radial, intensity: 60, manualGeometry: LensBlur.shape(.radial, at: CGPoint(x: 0.5, y: 0.5)))
        func draw(_ dragging: Bool) {
            _ = Renderer.shared.finished(photo, s, size: .preview, headroom: 1, cacheBefore: dragging ? LensBlur.step : nil, isDragging: dragging)
            _ = photo.blurLayers(s.withoutFinish, samples: dragging ? 48 : 192) { made += 1; return BlurLayers(behind: .empty(), front: nil) }
        }
        draw(false)
        for i in 1..<5 {
            s.vignette = Vignette(enabled: true, intensity: Double(i) * -10)
            s.monochrome.enabled = i > 2
            s.crop.normalizedRect.size.width = 1 - Double(i) / 10
            draw(true)
        }
        draw(false)
        #expect(made == 0)
    }
}

@MainActor @Suite(.serialized)
struct EffectsEditingTests {
    /// Whole canvas frames with everything on. Prints times, and fails only when far too slow.
    @Test(arguments: [1.0, 2]) func speed(_ scale: Double) async throws {
        guard var url = Fixtures.real.first else { return }
        if scale > 1 {
            let large = Fixtures.folder.appending(path: "large-effects.jpg"), image = try #require(CIImage(contentsOf: url, options: [.applyOrientationProperty: true]))
            try Renderer.shared.export.writeJPEGRepresentation(of: image.transformed(by: .init(scaleX: scale, y: scale)).settingProperties([:]), to: large, colorSpace: Renderer.displayP3)
            url = large
        }
        defer { if scale > 1 { try? FileManager.default.removeItem(at: url) } }
        let editor = Editor(), canvas = CGSize(width: 2560, height: 1600), view = CGSize(width: 1280, height: 800)
        await editor.load(url, fallbackFolder: Fixtures.folder.appending(path: UUID().uuidString))
        let photo = try #require(editor.photo)
        _ = await photo.subject.find(in: photo)
        guard await photo.depth.find(in: photo) else { return }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: 2560, height: 1600, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderWrite, .shaderRead]
        descriptor.storageMode = .private
        let target = try #require(Renderer.shared.device.makeTexture(descriptor: descriptor))
        for (look, a) in [("light", LayerAdjustment(exposure: 0.5, contrast: 20, temperature: 20, saturation: 20)), ("heavy", .strong)] {
            for (place, viewport) in [("Fit", Viewport()), ("100%", Viewport(zoom: 1))] {
                editor.change("x") {
                    ($0.globalAdjustments, $0.localEdits) = (a, fourEdits)
                    for i in 0..<4 { $0.localEdits[i].adjustments = a }
                    $0.lensBlur = LensBlur(enabled: true, intensity: 60, focusPoint: photo.subject.focus ?? CGPoint(x: 0.5, y: 0.5))
                    $0.monochrome.enabled = true
                    $0.vignette = Vignette(enabled: true, intensity: -50)
                    $0.crop = Crop().adapted(to: 5, nil, in: photo.size)
                }
                editor.viewport = viewport
                func frame(_ selected: UUID?, _ dragging: Bool) throws -> Double {
                    let t = ContinuousClock.now, buffer = try #require(Renderer.shared.queue.makeCommandBuffer())
                    let image = CanvasMetalView.compose(photo, editor.visibleState, viewport: editor.viewport, canvas: canvas, margin: 48, headroom: 1, selected: selected, isDragging: dragging,
                                                        whole: editor.showsWholePhoto ? editor.map(view: view, backing: 2) : nil)
                    try CanvasMetalView.encode(image, size: canvas, into: buffer) { target }
                    buffer.commit()
                    buffer.waitUntilCompleted()
                    return (ContinuousClock.now - t) / .milliseconds(1)
                }
                func median(_ selected: UUID?, _ change: (Double) -> Void) throws -> String {
                    _ = try frame(nil, false)
                    var times = [Double]()
                    for i in 0..<10 { change(Double(i)); times.append(try frame(selected, true)) }
                    let middle = times.dropFirst().sorted()[4]
                    #expect(middle < 150)
                    return "\(Int(times[0]))/\(String(format: "%.1f", middle))"
                }
                let vignette = try median(LensBlur.step) { i in editor.change("v") { $0.vignette.intensity = -50 - i } }
                let mono = try median(LensBlur.step) { i in editor.change("m") { $0.monochrome.redPercent = 20 + i } }
                let exposure = try median(nil) { i in editor.change("e") { $0.globalAdjustments.exposure = 0.3 + i / 100 } }
                editor.change("tight") { $0.crop = Crop(normalizedRect: CGRect(x: 0.35, y: 0.35, width: 0.3, height: 0.3), rotationDegrees: 5) }
                editor.viewport = viewport
                let tight = try median(nil) { i in editor.change("e") { $0.globalAdjustments.exposure = 0.3 + i / 100 } }
                editor.tab = .crop
                let turn = try median(LensBlur.step) { i in editor.turnCrop(to: 5 + i / 5); editor.commit("t") }
                let resize = try median(LensBlur.step) { i in editor.dragCrop(.init(x: 1, y: 1), from: editor.state.crop, by: CGSize(width: -i, height: -i)); editor.commit("c") }
                editor.tab = .adjust
                print("time effects \(Int(photo.size.width * photo.size.height / 1e6)) MP, \(look), \(place), first/median: vignette \(vignette) mono \(mono) exposure \(exposure) tight crop exposure \(tight) turn \(turn) resize \(resize)")
            }
        }
        Sidecar.waitForSaves()
        for saved in [Sidecar(photo: url, fingerprint: "").beside] { try? FileManager.default.removeItem(at: saved) }
    }

    @Test func stylesAndSteps() async throws {
        let folder = Fixtures.folder.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: "scene.jpg")
        try FileManager.default.copyItem(at: Fixtures.jpeg, to: url)
        let editor = Editor()
        await editor.load(url, fallbackFolder: folder)
        editor.tab = .effects
        let map = try #require(editor.map(view: CGSize(width: 900, height: 700), backing: 2))
        let actions: [(String, () -> Void)] = [
            ("mono", { editor.turnMonochrome(on: true) }), ("style", { editor.chooseStyle(.noir) }),
            ("red", { editor.change("Red") { $0.monochrome.redPercent = 80 } }), ("off", { editor.turnMonochrome(on: false) }),
            ("vignette", { editor.turnVignette(on: true) }), ("centre", { editor.moveVignette(to: CGPoint(x: 400, y: 300), map); editor.commit("Move Vignette") }),
        ]
        for (name, action) in actions {
            let before = editor.state, steps = editor.undoSteps.count
            action()
            let after = editor.state
            #expect(after != before && editor.undoSteps.count == steps + 1, "\(name)")
            editor.undo()
            #expect(editor.state == before)
            editor.redo()
            #expect(editor.state == after)
        }
        #expect(editor.state.monochrome.shown == .custom && editor.state.monochrome.style.redPercent == 45)
        let p = editor.vignetteCenter(map)
        #expect(abs(p.x - 400) < 1e-6 && abs(p.y - 300) < 1e-6)
        // Only one set of points at a time.
        #expect(editor.showsVignettePoint)
        editor.turnBlur(on: true)
        #expect(!editor.showsVignettePoint)
        editor.change("Strength") { $0.vignette.intensity = -50 }
        #expect(editor.showsVignettePoint)
        editor.turnVignette(on: false)
        #expect(!editor.showsVignettePoint && editor.state.vignette.intensity == -50)
        Sidecar.waitForSaves()
        let again = Editor()
        await again.load(url, fallbackFolder: folder)
        #expect(again.state == editor.state)
    }
}
