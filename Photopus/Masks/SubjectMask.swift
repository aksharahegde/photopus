import CoreImage
import Synchronization
import Vision

/// Finds a photo's subject once and keeps the mask for every Subject and Background edit.
final class SubjectMask: Sendable {
    private struct Found { var small, preview: CIImage; var full: CIImage? }

    private let found = Mutex<Found?>(nil)
    private let task = Mutex<Task<Bool, Never>?>(nil)

    var isFound: Bool { found.withLock { $0 != nil } }

    /// True if there is a subject. Later calls wait for, or reuse, the first one.
    func find(in photo: Photo) async -> Bool {
        let task = task.withLock { task in
            if let task { return task }
            let new = Task.detached(priority: .userInitiated) { await self.search(photo) }
            task = new
            return new
        }
        return await task.value
    }

    private func search(_ photo: Photo) async -> Bool {
        // Always the unedited SDR photo, so the mask never depends on the edits.
        let guide = Renderer.shared.bake(photo.plain(fullSize: false))
        guard let picture = Renderer.shared.export.createCGImage(guide, from: guide.extent, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!),
              let result = try? await ImageRequestHandler(picture).perform(GenerateForegroundInstanceMaskRequest()), !result.allInstances.isEmpty,
              let buffer = try? result.generateMask(for: result.allInstances) else { return false }
        let small = Renderer.shared.bake(CIImage(cvPixelBuffer: buffer, options: [.colorSpace: NSNull()]), format: .r16Float)
        let preview = Renderer.shared.bake(Self.refine(small, guide: guide), format: .r16Float)
        found.withLock { $0 = Found(small: small, preview: preview) }
        return true
    }

    /// The refined mask at preview size or full size. Nil when there is no subject.
    func image(for photo: Photo, fullSize: Bool) -> CIImage? {
        found.withLock { found in
            guard let mask = found else { return nil }
            guard fullSize else { return mask.preview }
            if let full = mask.full { return full }
            let full = Renderer.shared.bake(Self.refine(mask.small, guide: photo.plain(fullSize: true)), format: .r16Float)
            found?.full = full
            return full
        }
    }

    func releaseFull() { found.withLock { $0?.full = nil } }

    /// Moves the mask's edge onto the photo's. Clamping between a shrunk and a grown copy keeps
    /// solid areas solid. Values were chosen by testing: see docs/research.md, "Subject masks".
    static func refine(_ small: CIImage, guide: CIImage) -> CIImage {
        let extent = guide.extent
        func enlarge(_ image: CIImage) -> CIImage {
            image.transformed(by: .init(scaleX: extent.width / image.extent.width, y: extent.height / image.extent.height))
        }
        // The filter has no typed Swift version.
        let refined = small.applyingFilter("CIGuidedFilter", parameters: ["inputGuideImage": guide, kCIInputRadiusKey: 4, "inputEpsilon": 0.001])
        func edge(_ filter: String) -> CIImage {
            enlarge(small.clampedToExtent().applyingFilter(filter, parameters: [kCIInputRadiusKey: 6])
                .applyingGaussianBlur(sigma: 1).cropped(to: small.extent))
        }
        return enlarge(refined.applyingFilter("CIColorClamp"))
            .applyingFilter("CIMinimumCompositing", parameters: [kCIInputBackgroundImageKey: edge("CIMorphologyMaximum")])
            .applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: edge("CIMorphologyMinimum")])
            .cropped(to: extent)
    }
}
