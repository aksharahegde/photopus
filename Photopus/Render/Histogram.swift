import CoreImage

/// The Adjust tab's histogram, from docs/phases/phase-43.md: how many pixels of the finished SDR photo fall in each of 256 levels, per channel.
struct Histogram: Equatable, Sendable {
    static let bins = 256
    /// Over 0.1% of the pixels at an end counts as clipped.
    static let clippedShare: Float = 0.001

    /// Each channel's share of the pixels per level, 0 (black) to 255 (white).
    var red: [Float], green: [Float], blue: [Float]
    /// The same for each pixel's brightest channel: its ends are what Show Clipping paints.
    var brightest: [Float]

    /// All channels black, as the overlay paints blue.
    var clipsShadows: Bool { brightest[0] > Self.clippedShare }
    /// Any channel white, as the overlay paints red.
    var clipsHighlights: Bool { brightest[Self.bins - 1] > Self.clippedShare }

    /// In the background: the finished photo at the drag size, in SDR, with the sRGB curve, as a file would hold it.
    nonisolated static func measure(_ photo: Photo, _ state: EditDocumentState) -> Histogram? {
        Renderer.$isBackground.withValue(true) {
            // A quick lens blur: the histogram doesn't need the precise one, and must not replace the canvas's cached layers.
            let image = Renderer.shared.finished(photo, state, size: .draft, headroom: 1, isDragging: true)
            guard !image.extent.isEmpty, !image.extent.isInfinite else { return nil }
            func levels(_ image: CIImage) -> [Float] {
                let counted = image.applyingFilter("CILinearToSRGBToneCurve").applyingFilter("CIAreaHistogram", parameters: [
                    kCIInputExtentKey: CIVector(cgRect: image.extent), "inputCount": bins, kCIInputScaleKey: 1,
                ])
                var values = [Float](repeating: 0, count: bins * 4)
                Renderer.shared.background.render(counted, toBitmap: &values, rowBytes: bins * 16, bounds: CGRect(x: 0, y: 0, width: bins, height: 1),
                                                  format: .RGBAf, colorSpace: nil)
                return values
            }
            let rgb = levels(image), top = levels(Kernels.brightestChannel(image))
            func channel(_ values: [Float], _ c: Int) -> [Float] {
                let raw = stride(from: c, to: values.count, by: 4).map { values[$0] }, total = raw.reduce(0, +)
                return total > 0 ? raw.map { $0 / total } : raw
            }
            return Histogram(red: channel(rgb, 0), green: channel(rgb, 1), blue: channel(rgb, 2), brightest: channel(top, 0))
        }
    }
}
