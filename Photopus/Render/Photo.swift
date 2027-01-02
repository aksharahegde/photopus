import CoreImage
import ImageIO
import Synchronization
import UniformTypeIdentifiers

enum PhotoError: Error, Equatable {
    case unsupported
    case damaged
    case tooLarge

    var text: String {
        switch self {
        case .unsupported: "Photopus doesn’t support this file type."
        case .tooLarge: "Photopus can open photos of up to 500 megapixels."
        case .damaged: "The file may be damaged or missing."
        }
    }
}

/// An opened photo. The original file is only ever read.
final class Photo: Sendable {
    /// Checked before decoding: a file of 400 KB can claim billions of pixels and use up all memory.
    static let mostPixels: CGFloat = 500_000_000
    private static let mostBytes = 4_000_000_000

    /// What people keep photos in. macOS reads many more formats, some of them old and rarely looked after,
    /// and a damaged or malicious file could use any of them, whatever its name says.
    private static let formats: Set<String> = {
        let known: Set = ["public.jpeg", "public.png", "public.tiff", "com.compuserve.gif", "com.microsoft.bmp", "org.webmproject.webp", "public.heic", "public.heics", "public.heif",
                          "public.avci", "public.avif", "public.avis", "public.jpeg-2000", "public.jpeg-xl", "public.mpo-image", "com.adobe.photoshop-image", "com.ilm.openexr-image"]
        let readable = CGImageSourceCopyTypeIdentifiers() as? [String] ?? []
        let allowed = readable.filter { known.contains($0) || UTType($0)?.conforms(to: .rawImage) == true }
        // For the whole app, once.
        CGImageSourceSetAllowableTypes(allowed as CFArray)
        return Set(allowed)
    }()

    /// Long edge of the preview image. Zooming in further switches to the full-size source.
    static let proxyLongEdge: CGFloat = 2560

    /// The whole file, read once. The photo can then be moved, renamed or deleted while it is open.
    let data: Data
    let size: CGSize
    let isRAW: Bool
    /// True when the file holds highlights brighter than SDR white.
    let isHDR: Bool
    private let headroom: Double

    /// Reused, because opening the RAW file again takes about 50 ms and changing a setting takes 3.
    private struct RAW { var filter: CIRAWFilter, temperature, tint: Double }
    private let raw: Mutex<RAW?>

    private struct Version: Equatable { var range: DynamicRange, exposure, temperature, tint: Double }
    private struct Cached { var proxy: CIImage, peak: Double }
    private let cache = Mutex<[(Version, Cached)]>([])
    /// What is below the edit being dragged. See `Renderer.graded`.
    private struct Below { var state: EditDocumentState, size: RenderSize, known: Known, image: CIImage }
    private let below = Mutex<Below?>(nil)
    private let half = Mutex<(Version, CIImage)?>(nil)
    let subject = SubjectMask()
    let areas = AreaMasks()
    let brush = BrushMasks()
    let depth = DepthMap()
    /// Only the latest: moving the focus makes new ones.
    let blurCache = Mutex<(BlurKey, isPrecise: Bool, BlurAmounts)?>(nil)
    let layersCache = Mutex<(LayersKey, BlurLayers)?>(nil)

    /// What has been found so far. A kept picture is outdated when more is known.
    struct Known: Equatable { var subject, areas, parts, depth: Bool }
    var known: Known { Known(subject: subject.isFound, areas: areas.isFound, parts: areas.arePartsFound, depth: depth.found != nil) }

    enum RenderSize {
        /// Half the preview's size, for drags that would otherwise stutter.
        case draft
        case preview, full
    }

    /// Everything the finished picture depends on.
    struct FinishedKey: Equatable { var state: EditDocumentState, headroom: Double, known: Known }
    /// The finished photo, for the canvas. Made in the background by `keepFinished`.
    private struct Finished { var full, preview: (key: FinishedKey, image: CIImage)? }
    private let finished = Mutex(Finished())
    private let prepared = Mutex<(FinishedKey, Renderer.Edited)?>(nil)

    func finishedKey(_ state: EditDocumentState, _ headroom: Double) -> FinishedKey {
        FinishedKey(state: state, headroom: headroom, known: known)
    }

    /// Nil unless it matches exactly.
    func keptFinished(_ state: EditDocumentState, headroom: Double, isFull: Bool = true) -> CIImage? {
        let key = finishedKey(state, headroom)
        return finished.withLock { let kept = isFull ? $0.full : $0.preview; return kept?.key == key ? kept?.image : nil }
    }

    /// Takes up to 0.4 s, so not on the main thread. Afterwards a frame takes 1 ms instead of up to 60.
    func keepFinished(_ state: EditDocumentState, headroom: Double, isFull: Bool = true) {
        let key = finishedKey(state, headroom), slot = isFull ? \Finished.full : \.preview
        guard keptFinished(state, headroom: headroom, isFull: isFull) == nil else { return }
        if isFull { releaseFinished() } // never two at once
        let image = Renderer.$isBackground.withValue(true) {
            Renderer.shared.bake(Renderer.shared.finished(self, state, size: isFull ? .full : .preview, headroom: headroom))
        }
        // Cancelled when an edit changed or the photo is back at Fit.
        if !Task.isCancelled, finishedKey(state, headroom) == key { finished.withLock { $0[keyPath: slot] = (key, image) } }
    }

    /// Only the full-size one. The other is small.
    func releaseFinished() { finished.withLock { $0.full = nil } }

    /// Every edit at full size, for exporting. Not on the main thread. Whoever asks while it is being made waits for it.
    func prepare(_ state: EditDocumentState) -> Renderer.Edited {
        let key = finishedKey(state, 0)
        return prepared.withLock { prepared in
            if let (old, edited) = prepared, old == key { return edited }
            prepared = nil
            let new = Renderer.$isBackground.withValue(true) {
                var edited = Renderer.shared.edited(self, state, size: .full)
                edited.image = Renderer.shared.bake(edited.image)
                return edited
            }
            prepared = (key, new)
            return new
        }
    }

    /// False while it is still being made.
    var isPrepared: Bool { prepared.withLockIfAvailable { $0 != nil } ?? false }

    /// Waits for `prepare`, so not on the main thread either.
    func releasePrepared() { prepared.withLock { $0 = nil } }

    private let fullBaked = Mutex<(Version, CIImage)?>(nil)

    init(url: URL) throws {
        guard let type = UTType(filenameExtension: url.pathExtension), type.conforms(to: .image),
              Self.formats.contains(type.identifier) || type.conforms(to: .rawImage) else {
            throw PhotoError.unsupported
        }
        guard let data = Data(contentsOfRegularFile: url, atMost: Self.mostBytes) else { throw PhotoError.damaged }
        self.data = data
        isRAW = type.conforms(to: .rawImage)

        if isRAW {
            guard let raw = CIRAWFilter(imageData: data, identifierHint: type.identifier), let image = raw.outputImage, !image.extent.isEmpty else {
                throw PhotoError.unsupported
            }
            size = image.extent.size
            guard size.width * size.height <= Self.mostPixels else { throw PhotoError.tooLarge }
            isHDR = false
            nonisolated(unsafe) let opened = RAW(filter: raw, temperature: Double(raw.neutralTemperature), tint: Double(raw.neutralTint))
            self.raw = Mutex(opened)
            headroom = 16 // RAW files do not say; the measured value is used.
        } else {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0,
                  let header = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = header[kCGImagePropertyPixelWidth] as? Double, let height = header[kCGImagePropertyPixelHeight] as? Double else { throw PhotoError.damaged }
            guard width * height <= Self.mostPixels else { throw PhotoError.tooLarge }
            guard CGImageSourceCreateImageAtIndex(source, 0, nil) != nil,
                  let image = CIImage(data: data, options: [.applyOrientationProperty: true, .expandToHDR: true]), !image.extent.isEmpty, !image.extent.isInfinite else {
                throw PhotoError.damaged
            }
            size = image.extent.size
            headroom = Double(image.contentHeadroom)
            isHDR = headroom > 1
            raw = Mutex(nil)
        }
    }

    /// The whole photo at full size, decoded into memory, with its corner at zero.
    func full(for state: EditDocumentState) -> CIImage {
        let wanted = version(for: state)
        // Core Image tone-maps lazily loaded HDR files whenever the destination is SDR, which would make
        // exports darker than the preview. Decoding into memory first avoids that, and decoding on every
        // frame would be too slow at 100% zoom anyway.
        // ponytail: 8 bytes per pixel, so 400 MB at 50 MP while zoomed in. Decode in tiles if that becomes a problem.
        if let (version, image) = fullBaked.withLock({ $0 }), version == wanted { return image }
        // Not inside the lock: the canvas asks `hasFull` meanwhile.
        let image = Renderer.shared.bake(decode(wanted, scale: 1))
        fullBaked.withLock { $0 = (wanted, image) }
        return image
    }

    /// False when `full` would have to decode the file again.
    func hasFull(for state: EditDocumentState) -> Bool {
        let wanted = version(for: state)
        return fullBaked.withLock { $0?.0 == wanted }
    }

    /// Frees the memory `full` holds.
    func releaseFull() {
        releaseFinished()
        fullBaked.withLock { $0 = nil }
        subject.releaseFull()
        areas.releaseFull()
    }

    func source(for state: EditDocumentState, size: RenderSize) -> CIImage {
        switch size {
        case .full: return full(for: state)
        case .preview: return proxy(for: state).image
        case .draft:
            let wanted = version(for: state), preview = proxy(for: state).image
            return half.withLock { cached in
                if let (version, image) = cached, version == wanted { return image }
                let image = Renderer.shared.bake(preview.transformed(by: .init(scaleX: 0.5, y: 0.5), highQualityDownsample: true))
                cached = (wanted, image)
                return image
            }
        }
    }

    /// The unedited SDR photo. Masks are always made from this.
    func plain(fullSize: Bool) -> CIImage {
        let wanted = Version(range: .sdr, exposure: 0, temperature: 0, tint: 0)
        guard fullSize else { return proxy(wanted).image }
        // Often the same as what is being edited.
        if let (version, image) = fullBaked.withLock({ $0 }), version == wanted { return image }
        return decode(wanted, scale: 1)
    }

    /// A mask stretched over `extent`. Nil when there is no subject, or none of that part of the scene, it has not been found yet, or nothing is painted.
    /// `isLive`: see `BrushMasks.image`.
    func mask(_ mask: Mask, in extent: CGRect, isLive: Bool = false) -> CIImage? {
        let isFull = max(extent.width, extent.height) > Self.proxyLongEdge
        func stretch(_ image: CIImage) -> CIImage {
            image.transformed(by: .init(scaleX: extent.width / image.extent.width, y: extent.height / image.extent.height))
                .clampedToExtent().cropped(to: extent)
        }
        switch mask {
        case .linearGradient, .radialGradient: return mask.gradient(in: extent)
        case .brush(let strokes):
            let scale = isFull ? 1 : min(1, Self.proxyLongEdge / max(size.width, size.height))
            return brush.image(strokes, size: CGSize(width: size.width * scale, height: size.height * scale), isLive: isLive).map(stretch)
        case .subject, .background:
            guard let image = subject.image(for: self, fullSize: isFull) else { return nil }
            return mask == .background ? Kernels.invertMask(stretch(image)) : stretch(image)
        case .sky, .water, .land, .plants, .buildings, .ground: return areas.image(mask, for: self, fullSize: isFull).map(stretch)
        }
    }

    func cached(_ state: EditDocumentState, _ size: RenderSize, make: () -> CIImage) -> CIImage {
        let known = known
        if let hit = below.withLock({ $0 }), hit.size == size, hit.known == known, hit.state == state { return hit.image }
        let image = make()
        below.withLock { $0 = Below(state: state, size: size, known: known, image: image) }
        return image
    }

    /// The preview-size photo, already rendered into memory, and its brightest value.
    func proxy(for state: EditDocumentState) -> (image: CIImage, peak: Double) { proxy(version(for: state)) }

    private func proxy(_ wanted: Version) -> (image: CIImage, peak: Double) {
        // A hit moves to the front, so Before & After's original stays while a drag makes new edited versions.
        let hit = cache.withLock { cache -> Cached? in
            guard let i = cache.firstIndex(where: { $0.0 == wanted }) else { return nil }
            let entry = cache.remove(at: i)
            cache.insert(entry, at: 0)
            return entry.1
        }
        if let hit { return (hit.proxy, hit.peak) }

        let scale = min(1, Self.proxyLongEdge / max(size.width, size.height))
        let image = Renderer.shared.bake(decode(wanted, scale: scale))
        // Scaling overshoots slightly at bright edges, so never trust more than the file can hold.
        let peak = wanted.range == .hdr ? max(1, min(headroom, Renderer.shared.brightest(image))) : 1
        // Three entries, so switching between HDR and SDR is instant, and Before & After's original survives a RAW drag.
        cache.withLock { $0 = Array(([(wanted, Cached(proxy: image, peak: peak))] + $0).prefix(3)) }
        return (image, peak)
    }

    private func version(for state: EditDocumentState) -> Version {
        let a = state.globalAdjustments
        return isRAW ? Version(range: state.dynamicRange, exposure: a.exposure, temperature: a.temperature, tint: a.tint)
                     : Version(range: state.dynamicRange, exposure: 0, temperature: 0, tint: 0)
    }

    private func decode(_ version: Version, scale: CGFloat) -> CIImage {
        var image: CIImage
        if isRAW {
            image = raw.withLock { raw in
                guard let raw else { return .empty() }
                raw.filter.scaleFactor = Float(scale)
                raw.filter.exposure = Float(version.exposure)
                raw.filter.neutralTemperature = Float(WhiteBalance.shifted(raw.temperature, by: version.temperature))
                raw.filter.neutralTint = Float(raw.tint + version.tint)
                raw.filter.extendedDynamicRangeAmount = version.range == .hdr ? 1 : 0
                return raw.filter.outputImage ?? .empty()
            }
        } else {
            image = Self.load(data, version.range) ?? .empty()
            if scale < 1 {
                image = image.clampedToExtent()
                    .applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: scale])
                    .cropped(to: CGRect(x: 0, y: 0, width: (size.width * scale).rounded(), height: (size.height * scale).rounded()))
            }
        }
        return image.transformed(by: .init(translationX: -image.extent.minX, y: -image.extent.minY))
    }

    private static func load(_ data: Data, _ range: DynamicRange) -> CIImage? {
        let image = CIImage(data: data, options: [.applyOrientationProperty: true, .expandToHDR: range == .hdr])
        // JPEG decoding can land slightly outside 0...1. Clip it, as Preview does.
        return range == .hdr ? image : image?.applyingFilter("CIColorClamp")
    }
}


