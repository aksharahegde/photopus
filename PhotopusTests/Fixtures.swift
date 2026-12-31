import CoreImage
import Foundation
@testable import Photopus

/// Photos made on the fly, so the tests never depend on private files.
enum Fixtures {
    static let folder: URL = {
        let temporary = FileManager.default.temporaryDirectory, url = temporary.appending(path: "PhotopusTests-\(UUID().uuidString)")
        // What earlier runs left behind, up to 200 MB each.
        for old in (try? FileManager.default.contentsOfDirectory(at: temporary, includingPropertiesForKeys: nil)) ?? [] where old.lastPathComponent.hasPrefix("PhotopusTests-") {
            // Another run may still be using a recent one.
            guard let made = try? old.resourceValues(forKeys: [.creationDateKey]).creationDate, made < .now - 3600 else { continue }
            try? FileManager.default.removeItem(at: old)
        }
        try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    static func color(_ r: Double, _ g: Double, _ b: Double) -> CIImage {
        CIImage(color: CIColor(red: r, green: g, blue: b, colorSpace: Renderer.workingSpace)!)
    }

    /// Smooth colour with stripes, hard edges and a grey ramp. `highlight` sets one patch's brightness.
    static func scene(width: CGFloat = 3000, height: CGFloat = 2000, highlight: Double = 1) -> CIImage {
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        func gradient(_ x0: CGFloat, _ x1: CGFloat, _ a: CIColor, _ b: CIColor) -> CIImage {
            CIImage(color: .clear).applyingFilter("CISmoothLinearGradient", parameters: [
                "inputPoint0": CIVector(x: x0, y: 0), "inputPoint1": CIVector(x: x1, y: height), "inputColor0": a, "inputColor1": b])
        }
        func c(_ r: Double, _ g: Double, _ b: Double) -> CIColor { CIColor(red: r, green: g, blue: b, colorSpace: Renderer.workingSpace)! }
        func patch(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ image: CIImage, over base: CIImage) -> CIImage {
            image.cropped(to: CGRect(x: x * width, y: y * height, width: w * width, height: h * height)).composited(over: base)
        }
        var image = CIFilter(name: "CISmoothLinearGradient", parameters: [
            "inputPoint0": CIVector(x: 0, y: 0), "inputPoint1": CIVector(x: width, y: height),
            "inputColor0": c(0.02, 0.05, 0.15), "inputColor1": c(0.8, 0.55, 0.3)])!.outputImage!
        let stripes = CIFilter(name: "CIStripesGenerator", parameters: [
            "inputColor0": c(0.1, 0.25, 0.08), "inputColor1": c(0.3, 0.5, 0.2), "inputWidth": width / 60, "inputSharpness": 0.5])!.outputImage!
        image = patch(0.05, 0.55, 0.3, 0.35, stripes, over: image)
        image = patch(0.45, 0.1, 0.2, 0.3, color(0.5, 0.05, 0.05), over: image)
        image = patch(0.7, 0.6, 0.2, 0.25, color(highlight, highlight, highlight), over: image)
        image = patch(0.1, 0.1, 0.2, 0.2, color(0.18, 0.18, 0.18), over: image)
        return image.cropped(to: rect)
    }

    static let jpeg = write("scene.jpg") {
        try Renderer.shared.export.writeJPEGRepresentation(of: scene(), to: $0, colorSpace: Renderer.displayP3, options: quality)
    }
    static let heif = write("scene.heic") {
        try Renderer.shared.export.writeHEIFRepresentation(of: scene(), to: $0, format: .RGBA8, colorSpace: Renderer.displayP3, options: quality)
    }
    static let hdr = write("hdr.jpg") {
        try Renderer.shared.export.writeJPEGRepresentation(of: scene(), to: $0, colorSpace: Renderer.displayP3,
                                                           options: quality.merging([.hdrImage: scene(highlight: 4)]) { $1 })
    }

    private static var quality: [CIImageRepresentationOption: Any] { [.init(rawValue: kCGImageDestinationLossyCompressionQuality as String): 0.98] }

    private static func write(_ name: String, _ body: (URL) throws -> Void) -> URL {
        let url = folder.appending(path: name)
        try! body(url)
        return url
    }

    /// Real photos from the folder in PHOTOPUS_TEST_PHOTOS. They are private and never in git.
    /// Keep that folder outside Documents, or macOS stops the tests to ask for permission.
    static let real: [URL] = {
        guard let path = ProcessInfo.processInfo.environment["PHOTOPUS_TEST_PHOTOS"] else { return [] }
        let root = URL(filePath: path)
        let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []
        return files.filter { ["jpg", "heic", "dng", "arw", "nef", "cr2", "cr3", "raf"].contains($0.pathExtension.lowercased()) }
            .sorted { $0.path < $1.path }
    }()
}

extension Renderer {
    func exportJPEG(_ photo: Photo, _ state: EditDocumentState, to url: URL) throws { try write(photo, state, ExportSettings(quality: 95), to: url) }
    func exportTIFF(_ photo: Photo, _ state: EditDocumentState, to url: URL) throws { try write(photo, state, ExportSettings(format: .tiff), to: url) }
}

extension CIImage {
    /// Linear Display P3 pixels, four floats each. `size` averages the image down first.
    func pixels(fit size: CGSize? = nil) -> [Float] {
        var image = self
        if let size {
            // Averages whole areas, so stripes and noise do not alias.
            let k = CGPoint(x: size.width / extent.width, y: size.height / extent.height)
            image = clampedToExtent().applyingFilter("CIBoxBlur", parameters: [kCIInputRadiusKey: 0.5 / k.x]).cropped(to: extent)
                .transformed(by: .init(scaleX: k.x, y: k.y))
        }
        let rect = CGRect(x: image.extent.minX.rounded(), y: image.extent.minY.rounded(),
                          width: size?.width ?? image.extent.width, height: size?.height ?? image.extent.height)
        var out = [Float](repeating: 0, count: Int(rect.width) * Int(rect.height) * 4)
        Renderer.shared.export.render(image, toBitmap: &out, rowBytes: Int(rect.width) * 16, bounds: rect,
                                      format: .RGBAf, colorSpace: Renderer.workingSpace)
        return out
    }

    /// Shrinks an export the way `Photo` shrinks the preview, so a comparison shows differences in the edits
    /// and not in the scaling.
    func shrunk(to preview: CGRect) -> CIImage {
        guard extent.width > preview.width else { return self }
        return clampedToExtent().applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: preview.width / extent.width]).cropped(to: preview)
    }

    /// The colour at a point given as fractions of the image, y up.
    func pixel(_ x: Double, _ y: Double) -> [Float] {
        cropped(to: CGRect(x: (extent.minX + extent.width * x).rounded(), y: (extent.minY + extent.height * y).rounded(), width: 1, height: 1)).pixels()
    }
}

extension LayerAdjustment {
    /// Every control pushed hard at once.
    static let strong = LayerAdjustment(
        exposure: 0.7, contrast: 50, highlights: -60, shadows: 60, whites: 30, blacks: -30, temperature: 25, tint: -15,
        saturation: 25, vibrance: 40, shadowGrade: .init(hue: 0.6, saturation: 0.5, luminance: 10),
        midtoneGrade: .init(hue: 0.3, saturation: 0.2, luminance: -5), highlightGrade: .init(hue: 0.1, saturation: 0.5, luminance: 15),
        clarity: 60, sharpening: 60)
}
