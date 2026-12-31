import CoreImage
import ImageIO
import Synchronization
import UniformTypeIdentifiers

enum PhotoError: Error, Equatable {
    case unsupported
    case damaged
}

/// An opened photo. The original file is only ever read.
final class Photo: Sendable {
    /// Long edge of the preview image. Zooming in further switches to the full-size source.
    static let proxyLongEdge: CGFloat = 2560

    let url: URL
    let size: CGSize
    let isRAW: Bool
    /// True when the file holds highlights brighter than SDR white.
    let isHDR: Bool
    private let headroom: Double

    private struct Version: Equatable { var range: DynamicRange, exposure, temperature, tint: Double }
    private struct Cached { var proxy: CIImage, peak: Double }
    private let cache = Mutex<[(Version, Cached)]>([])
    private let fullBaked = Mutex<(Version, CIImage)?>(nil)

    init(url: URL) throws {
        guard let type = UTType(filenameExtension: url.pathExtension), type.conforms(to: .image) else {
            throw PhotoError.unsupported
        }
        self.url = url
        isRAW = type.conforms(to: .rawImage)

        if isRAW {
            guard let raw = CIRAWFilter(imageURL: url), let image = raw.outputImage, !image.extent.isEmpty else {
                throw PhotoError.unsupported
            }
            size = image.extent.size
            isHDR = false
            headroom = 16 // RAW files do not say; the measured value is used.
        } else {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(source) > 0,
                  CGImageSourceCreateImageAtIndex(source, 0, nil) != nil,
                  let image = CIImage(contentsOf: url, options: [.applyOrientationProperty: true, .expandToHDR: true]), !image.extent.isEmpty, !image.extent.isInfinite else {
                throw PhotoError.damaged
            }
            size = image.extent.size
            headroom = Double(image.contentHeadroom)
            isHDR = headroom > 1
        }
    }

    /// The whole photo at full size, lazily decoded, with its corner at zero.
    func full(for state: EditDocumentState) -> CIImage {
        let wanted = version(for: state)
        guard wanted.range == .hdr || isRAW else { return decode(wanted, scale: 1) }
        // Core Image tone-maps lazily loaded HDR files whenever the destination is SDR, which would make
        // exports darker than the preview. Decoding into memory first avoids that, and RAW files are too
        // slow to decode on every frame.
        // ponytail: 8 bytes per pixel, so 400 MB at 50 MP. Decode in tiles if that becomes a problem.
        return fullBaked.withLock { cached in
            if let (version, image) = cached, version == wanted { return image }
            let image = Renderer.shared.bake(decode(wanted, scale: 1))
            cached = (wanted, image)
            return image
        }
    }

    /// The preview-size photo, already rendered into memory, and its brightest value.
    func proxy(for state: EditDocumentState) -> (image: CIImage, peak: Double) {
        let wanted = version(for: state)
        if let hit = cache.withLock({ $0.first { $0.0 == wanted }?.1 }) { return (hit.proxy, hit.peak) }

        let scale = min(1, Self.proxyLongEdge / max(size.width, size.height))
        let image = Renderer.shared.bake(decode(wanted, scale: scale))
        // Scaling overshoots slightly at bright edges, so never trust more than the file can hold.
        let peak = wanted.range == .hdr ? max(1, min(headroom, Renderer.shared.brightest(image))) : 1
        // Two entries, so switching between HDR and SDR is instant.
        cache.withLock { $0 = Array(([(wanted, Cached(proxy: image, peak: peak))] + $0).prefix(2)) }
        return (image, peak)
    }

    private func version(for state: EditDocumentState) -> Version {
        let a = state.globalAdjustments
        return isRAW ? Version(range: state.dynamicRange, exposure: a.exposure, temperature: a.temperature, tint: a.tint)
                     : Version(range: state.dynamicRange, exposure: 0, temperature: 0, tint: 0)
    }

    private func decode(_ version: Version, scale: CGFloat) -> CIImage {
        var image: CIImage
        if isRAW, let raw = CIRAWFilter(imageURL: url) {
            raw.scaleFactor = Float(scale)
            raw.exposure = Float(version.exposure)
            raw.neutralTemperature = Float(WhiteBalance.shifted(Double(raw.neutralTemperature), by: version.temperature))
            raw.neutralTint += Float(version.tint)
            raw.extendedDynamicRangeAmount = version.range == .hdr ? 1 : 0
            image = raw.outputImage ?? .empty()
        } else {
            image = Self.load(url, version.range) ?? .empty()
            if scale < 1 {
                image = image.clampedToExtent()
                    .applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: scale])
                    .cropped(to: CGRect(x: 0, y: 0, width: (size.width * scale).rounded(), height: (size.height * scale).rounded()))
            }
        }
        return image.transformed(by: .init(translationX: -image.extent.minX, y: -image.extent.minY))
    }

    private static func load(_ url: URL, _ range: DynamicRange) -> CIImage? {
        let image = CIImage(contentsOf: url, options: [.applyOrientationProperty: true, .expandToHDR: range == .hdr])
        // JPEG decoding can land slightly outside 0...1. Clip it, as Preview does.
        return range == .hdr ? image : image?.applyingFilter("CIColorClamp")
    }
}


