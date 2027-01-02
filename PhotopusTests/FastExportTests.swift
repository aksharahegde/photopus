import CoreImage
import ImageIO
import Testing
@testable import Photopus

@Suite(.serialized)
struct FastExportTests {
    /// Our PNG holds what macOS's own does, down to the metadata. Heights around the strip size of 64.
    @Test(arguments: [(1, 1), (1, 130), (63, 64), (129, 65), (300, 200)]) func pngMatchesTheSystems(_ width: Int, _ height: Int) async throws {
        let photo = try Photo(url: Fixtures.real.first ?? Fixtures.jpeg), space = ExportSettings.Profile.sRGB.space
        let picture = photo.proxy(for: EditDocumentState()).image.cropped(to: CGRect(x: 700, y: 500, width: width, height: height)).transformed(by: .init(translationX: -700, y: -500))
            .settingProperties(photo.metadata(location: true))
        let ours = try #require(PNG.data(picture, space)), theirs = try #require(Renderer.shared.export.pngRepresentation(of: picture, format: .RGBX8, colorSpace: space))
        func read(_ data: Data) throws -> (bytes: [UInt8], properties: NSDictionary, space: CFString?) {
            let source = try #require(CGImageSourceCreateWithData(data as CFData, nil)), image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
            #expect(CGImageSourceGetStatus(source) == .statusComplete)
            var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
            CGContext(data: &bytes, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: try #require(image.colorSpace),
                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)?.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return (bytes, try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil)), image.colorSpace?.name)
        }
        let (a, b) = (try read(ours), try read(theirs))
        #expect(a.bytes == b.bytes)
        #expect(a.bytes.count == width * height * 4)
        #expect(a.properties == b.properties, "\(a.properties) \(b.properties)")
        #expect(a.space == b.space)
    }

    /// Working ahead never changes the file, and an old preparation is never used.
    @Test func preparedIsTheSame() async throws {
        let photo = try Photo(url: Fixtures.hdr), a = Fixtures.folder.appending(path: "a.png"), b = Fixtures.folder.appending(path: "b.png")
        var state = EditDocumentState(globalAdjustments: .strong, localEdits: fourEdits)
        state.crop.rotationDegrees = 3
        try Renderer.shared.write(photo, state, ExportSettings(format: .png), to: a)
        photo.releasePrepared()
        var other = state
        other.globalAdjustments.exposure -= 1
        _ = photo.prepare(other)
        try Renderer.shared.write(photo, state, ExportSettings(format: .png), to: b)
        #expect(try Data(contentsOf: a) == Data(contentsOf: b))
    }

    /// The sheet starts the work, and closing it frees the memory.
    @MainActor @Test func theSheetPrepares() async throws {
        let editor = Editor()
        await editor.load(Fixtures.hdr, editsFolder: Fixtures.folder.appending(path: UUID().uuidString))
        let photo = try #require(editor.photo)
        editor.showsExport = true
        for _ in 0..<60 where !photo.isPrepared { try await Task.sleep(for: .milliseconds(50)) }
        #expect(photo.isPrepared)
        editor.cancelExport()
        for _ in 0..<60 where photo.isPrepared { try await Task.sleep(for: .milliseconds(50)) }
        #expect(!photo.isPrepared)
        await editor.export(to: Fixtures.folder.appending(path: "c.jpg"))
        for _ in 0..<60 where photo.isPrepared { try await Task.sleep(for: .milliseconds(50)) }
        #expect(!photo.isPrepared, "an export without the sheet frees it too")
    }
}

struct TiledExportTests {
    /// The background context has a memory limit, so Core Image draws a full-size photo in tiles. Their edges must not show in a smooth sky.
    @Test func tilesLeaveNoSeams() throws {
        let size = CGRect(x: 0, y: 0, width: 6000, height: 4000), url = Fixtures.folder.appending(path: "sky-\(UUID()).jpg")
        func c(_ r: Double, _ g: Double, _ b: Double) -> CIColor { CIColor(red: r, green: g, blue: b, colorSpace: Renderer.workingSpace)! }
        let sky = try #require(CIFilter(name: "CISmoothLinearGradient", parameters: [
            "inputPoint0": CIVector(x: 0, y: 0), "inputPoint1": CIVector(x: 3000, y: 4000), "inputColor0": c(0.5, 0.6, 0.75), "inputColor1": c(0.08, 0.2, 0.5)])?.outputImage).cropped(to: size)
        try Renderer.shared.export.writeJPEGRepresentation(of: sky, to: url, colorSpace: Renderer.displayP3, options: [:])
        defer { try? FileManager.default.removeItem(at: url) }
        let photo = try Photo(url: url)
        var state = EditDocumentState()
        (state.globalAdjustments.clarity, state.globalAdjustments.sharpening, state.globalAdjustments.noiseReduction, state.globalAdjustments.dehaze) = (40, 30, 40, 30)
        state.globalAdjustments.contrast = 25
        // The preview context has no limit.
        let whole = Renderer.shared.bake(Renderer.shared.edited(photo, state, size: .full).image), tiled = photo.prepare(state).image
        // Averaged over a few pixels, as the eye does, in the levels of a display.
        let shown = [tiled, whole].map { $0.applyingFilter("CILinearToSRGBToneCurve") }
        let difference = shown[0].applyingFilter("CIDifferenceBlendMode", parameters: [kCIInputBackgroundImageKey: shown[1]])
            .clampedToExtent().applyingFilter("CIBoxBlur", parameters: [kCIInputRadiusKey: 8]).cropped(to: size)
        let levels = Renderer.shared.brightest(difference) * 255
        #expect(levels < 0.75, "\(levels) of one 8-bit level")
    }
}
