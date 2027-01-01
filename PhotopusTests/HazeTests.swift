import CoreImage
import Foundation
import Testing
import Vision
@testable import Photopus

/// The haze measure and the filter, on made-up images: a clear scene, and the same scene seen through haze.
struct HazeTests {
    static let airlight: Float = 0.8

    /// Colourful stripes, each with something dark in it. `haze` is how much airlight is mixed in,
    /// growing towards the top, as a far hillside would: `I = J·t + A·(1 − t)` with `t = 1 − haze × y`.
    static func scene(haze: Float, size: Int = 900) -> (image: CIImage, pixels: [Float]) {
        var pixels = [Float](repeating: 1, count: size * size * 4)
        let colours: [(Float, Float, Float)] = [(0.5, 0.08, 0.04), (0.05, 0.3, 0.06), (0.04, 0.08, 0.4), (0.3, 0.25, 0.02), (0.02, 0.02, 0.02)]
        for y in 0..<size {
            let t = 1 - haze * Float(y) / Float(size)
            for x in 0..<size {
                let c = colours[x / 30 % colours.count], i = (y * size + x) * 4
                (pixels[i], pixels[i + 1], pixels[i + 2]) = (c.0 * t + airlight * (1 - t), c.1 * t + airlight * (1 - t), c.2 * t + airlight * (1 - t))
            }
        }
        // The brightest patch of haze, as the sky would be.
        for y in size - 40..<size { for x in 0..<size { let i = (y * size + x) * 4; (pixels[i], pixels[i + 1], pixels[i + 2]) = (airlight, airlight, airlight) } }
        let image = CIImage(bitmapData: pixels.withUnsafeBytes { Data($0) }, bytesPerRow: size * 16, size: CGSize(width: size, height: size), format: .RGBAf, colorSpace: Renderer.workingSpace)
        return (image, pixels)
    }

    static func pixels(_ image: CIImage) -> [Float] {
        let w = Int(image.extent.width), h = Int(image.extent.height)
        var p = [Float](repeating: 0, count: w * h * 4)
        Renderer.shared.export.render(image, toBitmap: &p, rowBytes: w * 16, bounds: image.extent, format: .RGBAf, colorSpace: Renderer.workingSpace)
        return p
    }

    /// Near at the top row, far at the bottom, the way `scene` adds its haze.
    static func depth(_ size: Int) -> DepthMap.Found {
        DepthMap.Found(values: (0..<size * size).map { 1 - Float($0 / size) / Float(size) }, width: size, height: size, small: .empty(), guide: .empty())
    }

    static func haze(_ image: CIImage) -> Double {
        let small = image.transformed(by: .init(scaleX: 512 / image.extent.width, y: 512 / image.extent.height), highQualityDownsample: true)
        return AutoFacts.haze(pixels(small), width: 512, height: 512, skip: [], depth: depth(512)).haze
    }

    @Test func measuresTheHazeThatIsThere() {
        let clear = Self.haze(Self.scene(haze: 0).image), hazy = Self.haze(Self.scene(haze: 0.7).image)
        #expect(clear < 0.05, "clear: \(clear)")
        #expect(hazy > 0.25, "hazy: \(hazy)")
        let (_, airlight) = AutoFacts.haze(Self.pixels(Self.scene(haze: 0.7).image), width: 900, height: 900, skip: [], depth: nil)
        #expect(abs(airlight - Double(Self.airlight)) < 0.02)
    }

    /// Pale sand is pale near and far, which is not haze, though its dark channel is high everywhere. Without depth, nothing.
    @Test func paleEverywhereIsNotHaze() {
        let size = 512
        var pixels = [Float](repeating: 1, count: size * size * 4)
        for i in 0..<size * size { (pixels[i * 4], pixels[i * 4 + 1], pixels[i * 4 + 2]) = (0.5, 0.42, 0.33) }
        #expect(AutoFacts.haze(pixels, width: size, height: size, skip: [], depth: Self.depth(size)).haze < 0.02)
        #expect(AutoFacts.haze(Self.pixels(Self.scene(haze: 0.7).image), width: 900, height: 900, skip: [], depth: nil).haze == 0)
    }

    /// Haze added with a known airlight, then taken out at 100: the dark channel falls, and the colours come back.
    @Test func takesOutTheHaze() {
        let (hazy, _) = Self.scene(haze: 0.6)
        let cleared = RenderGraph.adjust(hazy, LayerAdjustment(haze: 100))
        let before = Self.haze(hazy), after = Self.haze(cleared)
        #expect(after < before * 0.6, "\(before) → \(after)")
        // A red stripe halfway up, where t was 0.7: its red against green should be nearer the clear 0.5 : 0.08.
        let (clear, _) = Self.scene(haze: 0)
        func ratio(_ image: CIImage) -> Double {
            let p = Self.pixels(image.cropped(to: CGRect(x: 5, y: 450, width: 1, height: 1)))
            return Double(p[0] / max(p[1], 1e-4))
        }
        #expect(ratio(cleared) > ratio(hazy) * 1.5, "\(ratio(hazy)) → \(ratio(cleared)), clear \(ratio(clear))")
    }

    @Test func negativeAddsHaze() {
        let (clearish, _) = Self.scene(haze: 0.3)
        let hazier = RenderGraph.adjust(clearish, LayerAdjustment(haze: -100))
        #expect(Self.haze(hazier) > Self.haze(clearish))
    }

    @Test func nothingAtZeroAndOldFilesStayTheSame() throws {
        let plain = Self.scene(haze: 0.5).image
        #expect(RenderGraph.adjust(plain, LayerAdjustment()) === plain)
        let json = try JSONEncoder().encode(LayerAdjustment())
        #expect(!String(decoding: json, as: UTF8.self).contains("haze"), "not written when 0")
        var a = LayerAdjustment()
        a.dehaze = 0
        #expect(a == LayerAdjustment())
    }

    /// A hard edge between a dark near hill and bright haze: no glow wider than a couple of pixels on either side.
    @Test func noHaloAtAnEdge() {
        let size = 800
        var pixels = [Float](repeating: 1, count: size * size * 4)
        for y in 0..<size { for x in 0..<size {
            let i = (y * size + x) * 4, v: Float = x < size / 2 ? 0.05 : 0.6
            (pixels[i], pixels[i + 1], pixels[i + 2]) = (v, v * 1.1, v * 1.2)
        } }
        let image = CIImage(bitmapData: pixels.withUnsafeBytes { Data($0) }, bytesPerRow: size * 16, size: CGSize(width: size, height: size), format: .RGBAf, colorSpace: Renderer.workingSpace)
        let p = Self.pixels(RenderGraph.adjust(image, LayerAdjustment(haze: 100)).cropped(to: CGRect(x: 0, y: 400, width: size, height: 1)))
        func g(_ x: Int) -> Float { p[x * 4 + 1] }
        // Each side is flat away from the edge, so 3 px in should already read like 100 px in.
        #expect(abs(g(size / 2 - 3) - g(size / 2 - 100)) < max(g(size / 2 - 100), 0.01) * 0.15, "dark side: \(g(size / 2 - 3)) vs \(g(size / 2 - 100))")
        #expect(abs(g(size / 2 + 3) - g(size / 2 + 100)) < g(size / 2 + 100) * 0.15, "bright side: \(g(size / 2 + 3)) vs \(g(size / 2 + 100))")
    }

    /// The preview and a full-size export agree, on a photo and in a local edit, the same way `EffectsTests` checks.
    @Test func previewAndExportMatch() throws {
        let photo = try Photo(url: Fixtures.jpeg)
        var s = EditDocumentState()
        s.globalAdjustments.dehaze = 80
        s.localEdits.append(LocalEdit(name: "b", mask: .linearGradient(start: CGPoint(x: 0.5, y: 0.2), end: CGPoint(x: 0.5, y: 0.8), feather: 0.5), adjustments: LayerAdjustment(haze: -50)))
        let preview = Renderer.shared.finished(photo, s, size: .preview, headroom: 1), export = Renderer.shared.finished(photo, s, size: .full, headroom: 1)
        let size = CGSize(width: 240, height: 160)
        let errors = zip(preview.pixels(fit: size), export.shrunk(to: preview.extent).pixels(fit: size)).map { abs(pow(max($0, 0), 1 / 2.2) - pow(max($1, 0), 1 / 2.2)) }.sorted()
        let mean = errors.reduce(0, +) / Float(errors.count), p99 = errors[errors.count * 99 / 100]
        #expect(mean < 0.005 && p99 < 0.025, "mean \(mean), 99% \(p99)")
    }
}

/// Auto's rule, without any photo.
struct HazeRuleTests {
    private func landscape(haze: Double) -> AutoFacts {
        var f = AutoFacts(haze: haze, airlight: 0.6)
        f.sky = 0.3
        return f
    }

    private func plan(_ f: AutoFacts, for state: EditDocumentState = EditDocumentState()) -> LayerAdjustment { AutoEdit.plan(f, for: state).globalAdjustments }

    @Test func onlyHazyLandscapes() {
        #expect(plan(landscape(haze: 0.05)).dehaze == 0, "clear")
        #expect(plan(landscape(haze: 0.19)).dehaze == 0, "just under")
        #expect(plan(landscape(haze: 0.26)).dehaze == 46)
        #expect(plan(landscape(haze: 0.9)).dehaze == 60, "at most")
        var portrait = landscape(haze: 0.5)
        (portrait.hasPerson, portrait.subjects, portrait.subjectShare) = (true, 1, 0.3)
        #expect(plan(portrait).dehaze == 0, "not on faces")
        for label in ["snow", "night_sky", "document"] {
            var f = landscape(haze: 0.5)
            f.labels = [label: 0.9]
            #expect(plan(f).dehaze == 0, "not on \(label)")
        }
        var sunset = landscape(haze: 0.26)
        sunset.labels = ["sunset_sunrise": 0.9]
        #expect(plan(sunset).dehaze == 23, "half at sunset")
        #expect(plan(landscape(haze: .nan)).dehaze == 0)
    }

    @Test func keepsYoursAndMakesUpForTheDarkening() {
        var yours = EditDocumentState()
        yours.globalAdjustments.dehaze = -20
        #expect(plan(landscape(haze: 0.5), for: yours).dehaze == -20)
        let without = plan(landscape(haze: 0.05)).exposure, with = plan(landscape(haze: 0.4)).exposure
        #expect(with > without, "\(without) → \(with)")
        #expect(with - without <= 0.5)
        var exposed = EditDocumentState()
        exposed.globalAdjustments.exposure = 0.2
        #expect(plan(landscape(haze: 0.4), for: exposed).exposure == 0.2, "an exposure of yours stays")
    }
}

/// Files that use it say schema 4.
@MainActor
struct HazeEditorTests {
    @Test func filesThatUseItSayFour() async throws {
        let edits = Fixtures.folder.appending(path: UUID().uuidString), editor = Editor()
        await editor.load(Fixtures.jpeg, editsFolder: edits)
        func version() throws -> Int {
            Sidecar.waitForSaves()
            let files = try FileManager.default.contentsOfDirectory(at: edits, includingPropertiesForKeys: nil).filter { $0.pathExtension == "photopus" }
            return try JSONDecoder().decode(EditDocumentState.self, from: Data(contentsOf: #require(files.first))).schemaVersion
        }
        editor.change("Exposure") { $0.globalAdjustments.exposure = 0.3 }
        #expect(try version() == 1)
        editor.change("Dehaze") { $0.globalAdjustments.dehaze = 30 }
        #expect(try version() == 4)
        let again = Editor()
        await again.load(Fixtures.jpeg, editsFolder: edits)
        #expect(again.state.globalAdjustments.dehaze == 30 && !again.isLocked)
        editor.undo()
        #expect(try version() == 1)
    }

    @Test func tasteNeverTakesItBelowZero() async throws {
        let editor = Editor()
        editor.taste.keep(Taste.Sample(photo: "other", features: Taste.features(AutoFacts()), offset: LayerAdjustment(haze: -10)))
        await editor.load(Fixtures.jpeg, editsFolder: Fixtures.folder.appending(path: UUID().uuidString))
        editor.applyAuto(AutoFacts(middle: -2))
        #expect(editor.state.globalAdjustments.dehaze == 0)
    }
}

/// Real photos: which are hazy, and what Auto's Dehaze does to them. Uses PHOTOPUS_TEST_PHOTOS, and writes before and
/// after JPEGs to PHOTOPUS_HAZE_SHEET when it is set, for checking by eye.
@Suite(.serialized)
struct HazeRealPhotoTests {
    @Test(.enabled(if: !Fixtures.real.isEmpty, "needs the test photos"))
    func measure() async throws {
        let sheet = ProcessInfo.processInfo.environment["PHOTOPUS_HAZE_SHEET"].map { URL(filePath: $0) }
        for url in Fixtures.real {
            let photo = try Photo(url: url), f = await AutoFacts.look(at: photo)
            let auto = AutoEdit.plan(f, for: EditDocumentState())
            var without = auto
            (without.globalAdjustments.dehaze, without.globalAdjustments.exposure) = (0, auto.globalAdjustments.exposure - (auto.globalAdjustments.dehaze > 0 ? AutoEdit.dehazeDrop(f, amount: auto.globalAdjustments.dehaze) : 0))
            // Measured again, the way Auto would see the edited photo, so the haze is the land's.
            func look(_ s: EditDocumentState, _ name: String) async throws -> (haze: Double, middle: Double, image: CIImage) {
                let image = Renderer.shared.finished(photo, s, size: .preview, headroom: 1)
                let file = Fixtures.folder.appending(path: "\(url.deletingPathExtension().lastPathComponent)-\(name).jpg")
                try Renderer.shared.export.writeJPEGRepresentation(of: image, to: file, colorSpace: Renderer.displayP3)
                let again = await AutoFacts.look(at: try Photo(url: file))
                return (again.haze, again.middle, image)
            }
            let a = try await look(without, "a"), b = try await look(auto, "b")
            let labels = try await ImageRequestHandler(photo.plain(fullSize: false)).perform(ClassifyImageRequest()).filter { $0.confidence > 0.1 }.prefix(6).map { "\($0.identifier) \(String(format: "%.2f", $0.confidence))" }
            print(String(format: "value haze %@: haze %.3f airlight %.3f sky %.2f kind %@ scenes %@ → dehaze %.0f exposure +%.2f | land haze %.3f → %.3f, middle %.2f → %.2f | %@",
                         url.lastPathComponent, f.haze, f.airlight, f.sky, "\(AutoEdit.kind(f))", "\(AutoEdit.scenes(f).map { "\($0)" }.sorted())",
                         auto.globalAdjustments.dehaze, auto.globalAdjustments.exposure - without.globalAdjustments.exposure, a.haze, b.haze, a.middle, b.middle, labels.joined(separator: ", ")))
            if let sheet, auto.globalAdjustments.dehaze > 0 || f.haze > 0.1 {
                try FileManager.default.createDirectory(at: sheet, withIntermediateDirectories: true)
                for (name, image) in [("a", a.image), ("b", b.image)] {
                    try Renderer.shared.export.writeJPEGRepresentation(of: image, to: sheet.appending(path: "\(url.deletingPathExtension().lastPathComponent)-\(name).jpg"), colorSpace: Renderer.displayP3)
                }
            }
        }
    }
}

/// For tuning the slider by eye: each photo in PHOTOPUS_TEST_PHOTOS with only Dehaze at −50, 0, 30, 60 and 100, side by
/// side, written to PHOTOPUS_HAZE_STRIP.
struct HazeStrip {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["PHOTOPUS_HAZE_STRIP"] != nil && !Fixtures.real.isEmpty, "needs PHOTOPUS_HAZE_STRIP"))
    func write() throws {
        let folder = URL(filePath: ProcessInfo.processInfo.environment["PHOTOPUS_HAZE_STRIP"]!)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for url in Fixtures.real {
            let photo = try Photo(url: url)
            var strip = CIImage.empty(), x: CGFloat = 0
            for amount in [-50.0, 0, 30, 60, 100] {
                var s = EditDocumentState()
                s.globalAdjustments.dehaze = amount
                let image = Renderer.shared.finished(photo, s, size: .preview, headroom: 1)
                let k = 480 / image.extent.width, small = image.transformed(by: .init(scaleX: k, y: k), highQualityDownsample: true)
                strip = small.transformed(by: .init(translationX: x - small.extent.minX, y: -small.extent.minY)).composited(over: strip)
                x += small.extent.width + 8
            }
            try Renderer.shared.export.writeJPEGRepresentation(of: strip.composited(over: CIImage(color: .white).cropped(to: strip.extent)), to: folder.appending(path: url.lastPathComponent), colorSpace: Renderer.displayP3)
        }
    }
}
