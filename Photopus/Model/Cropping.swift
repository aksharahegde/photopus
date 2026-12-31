import CoreGraphics

/// The maths of cropping a turned photo. Everything is in pixels of the uncropped photo, with y up. The photo turns
/// around its own centre, and the crop is an upright rectangle on top of it, so it can reach past the photo's sides.
extension Crop {
    /// What the canvas and export show, in whole pixels.
    func pixels(in photo: CGSize) -> CGRect {
        let r = rect(in: photo), size = CGSize(width: max(r.width.rounded(), 1), height: max(r.height.rounded(), 1))
        var origin = CGPoint(x: r.minX.rounded(), y: r.minY.rounded())
        if rotationDegrees == 0 {
            origin.x = min(max(origin.x, 0), max(photo.width - size.width, 0))
            origin.y = min(max(origin.y, 0), max(photo.height - size.height, 0))
        }
        return CGRect(origin: origin, size: size)
    }

    func rect(in photo: CGSize) -> CGRect {
        let r = normalizedRect
        return CGRect(x: r.minX * photo.width, y: r.minY * photo.height, width: r.width * photo.width, height: r.height * photo.height)
    }

    func with(_ rect: CGRect, in photo: CGSize) -> Crop {
        var new = self
        new.normalizedRect = CGRect(x: rect.minX / photo.width, y: rect.minY / photo.height, width: rect.width / photo.width, height: rect.height / photo.height)
        return new
    }

    /// Saved files can be edited by hand or damaged. A crop that makes no sense becomes the whole photo.
    func checked(in photo: CGSize) -> Crop {
        let r = normalizedRect
        guard [r.minX, r.minY, r.width, r.height, rotationDegrees].allSatisfy(\.isFinite), r.width > 0, r.height > 0, abs(rotationDegrees) <= 45,
              rect(in: photo).width >= 1, rect(in: photo).height >= 1,
              Self.contains(rect(in: photo), rotationDegrees, photo, tolerance: 1) else { return Crop() }
        var crop = self
        if let preset = aspectRatioPreset { crop.aspectRatioPreset = Self.ratio(preset, photo).map { (0.001...1000).contains($0) } == true ? preset : nil }
        return crop
    }

    /// 64 pixels, or the short side of a smaller photo.
    static func smallest(_ photo: CGSize) -> CGFloat { min(64, photo.width, photo.height) }

    /// Where a point of the turned photo is in the photo itself.
    private static func source(_ p: CGPoint, _ degrees: Double, _ photo: CGSize) -> CGPoint { turned(p, -degrees, photo) }

    /// Where a point of the photo is in the turned photo.
    static func turned(_ p: CGPoint, _ degrees: Double, _ photo: CGSize) -> CGPoint {
        let a = degrees * .pi / 180, x = p.x - photo.width / 2, y = p.y - photo.height / 2
        return CGPoint(x: photo.width / 2 + x * cos(a) - y * sin(a), y: photo.height / 2 + x * sin(a) + y * cos(a))
    }

    private static func corners(_ r: CGRect, _ degrees: Double, _ photo: CGSize) -> [CGPoint] {
        [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)].map { source($0, degrees, photo) }
    }

    static func contains(_ r: CGRect, _ degrees: Double, _ photo: CGSize, tolerance: CGFloat = 1e-4) -> Bool {
        corners(r, degrees, photo).allSatisfy {
            $0.x >= -tolerance && $0.y >= -tolerance && $0.x <= photo.width + tolerance && $0.y <= photo.height + tolerance
        }
    }

    /// As far from `start` towards `target` as the photo allows. `start` has to be inside.
    static func limited(_ start: CGRect, _ target: CGRect, _ degrees: Double, _ photo: CGSize) -> CGRect {
        var t: CGFloat = 1
        for (a, b) in zip(corners(start, degrees, photo), corners(target, degrees, photo)) {
            for (from, to, end) in [(a.x, b.x, photo.width), (a.y, b.y, photo.height)] {
                if to < 0 { t = min(t, max(from, 0) / max(from - to, 1e-9)) }
                if to > end { t = min(t, max(end - from, 0) / max(to - from, 1e-9)) }
            }
        }
        func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * t }
        return CGRect(x: mix(start.minX, target.minX), y: mix(start.minY, target.minY), width: mix(start.width, target.width), height: mix(start.height, target.height))
    }

    /// This crop at another angle and ratio. The part of the photo in its middle stays there, and the area stays
    /// about the same. It gets smaller only where the photo ends.
    func adapted(to degrees: Double, _ preset: String?, in photo: CGSize) -> Crop {
        let r = rect(in: photo), p = Self.source(CGPoint(x: r.midX, y: r.midY), rotationDegrees, photo), center = Self.turned(p, degrees, photo)
        var (w, h) = (r.width, r.height)
        if let ratio = Self.ratio(preset, photo) { (w, h) = ((w * h * ratio).squareRoot(), (w * h / ratio).squareRoot()) }
        let c = abs(cos(degrees * .pi / 180)), s = abs(sin(degrees * .pi / 180))
        let k = max(0, min(1, min(p.x, photo.width - p.x) / ((w * c + h * s) / 2), min(p.y, photo.height - p.y) / ((w * s + h * c) / 2)))
        var new = with(CGRect(x: center.x - w * k / 2, y: center.y - h * k / 2, width: w * k, height: h * k), in: photo)
        (new.rotationDegrees, new.aspectRatioPreset) = (degrees, preset)
        return new
    }

    func isSame(as other: Crop) -> Bool {
        let a = normalizedRect, b = other.normalizedRect
        return aspectRatioPreset == other.aspectRatioPreset && abs(rotationDegrees - other.rotationDegrees) < 1e-9
            && [a.minX - b.minX, a.minY - b.minY, a.width - b.width, a.height - b.height].allSatisfy { abs($0) < 1e-9 }
    }

    // MARK: Ratios

    /// Width divided by height. Nil for Freeform. "original" and "flipped" follow the photo, the rest look like "3:2".
    static func ratio(_ preset: String?, _ photo: CGSize) -> CGFloat? {
        switch preset {
        case nil: return nil
        case "original": return photo.width / photo.height
        case "flipped": return photo.height / photo.width
        case let preset?:
            let parts = preset.split(separator: ":").compactMap { Double($0) }
            return parts.count == 2 && parts[0] > 0 && parts[1] > 0 ? parts[0] / parts[1] : nil
        }
    }

    static func flipped(_ preset: String?) -> String? {
        switch preset {
        case "original": "flipped"
        case "flipped": "original"
        default: preset?.split(separator: ":").reversed().joined(separator: ":")
        }
    }

    // MARK: Dragging the frame

    /// Which sides a handle moves: -1 is left or bottom, 1 is right or top. Zero in both moves the whole frame.
    struct Handle: Hashable {
        var x, y: Int
        static let all = [Handle(x: -1, y: 1), Handle(x: 0, y: 1), Handle(x: 1, y: 1), Handle(x: 1, y: 0), Handle(x: 1, y: -1), Handle(x: 0, y: -1), Handle(x: -1, y: -1), Handle(x: -1, y: 0)]
        static let move = Handle(x: 0, y: 0)
    }

    /// `offset` is how far the handle was dragged from where this crop has it. `ratio` keeps the shape.
    func dragged(_ handle: Handle, by offset: CGSize, ratio: CGFloat?, in photo: CGSize) -> Crop {
        let start = rect(in: photo), least = Self.smallest(photo)
        /// One direction after the other, so the frame slides along a side it has reached. The first goes
        /// again, because moving the second can make room.
        func slide(_ step: (CGRect, _ sideways: Bool) -> CGRect) -> CGRect {
            [true, false, true].reduce(start) { Self.limited($0, step($0, $1), rotationDegrees, photo) }
        }
        if handle == .move {
            return with(slide { r, sideways in
                var r = r
                if sideways { r.origin.x = start.minX + offset.width } else { r.origin.y = start.minY + offset.height }
                return r
            }, in: photo)
        }
        let w = max(start.width + offset.width * CGFloat(handle.x), min(least, start.width)), h = max(start.height + offset.height * CGFloat(handle.y), min(least, start.height))
        /// The side or corner opposite the handle stays. Without one, the middle does.
        func resized(_ r: CGRect, _ w: CGFloat, _ h: CGFloat) -> CGRect {
            CGRect(x: handle.x > 0 ? r.minX : handle.x < 0 ? r.maxX - w : r.midX - w / 2, y: handle.y > 0 ? r.minY : handle.y < 0 ? r.maxY - h : r.midY - h / 2, width: w, height: h)
        }
        guard let ratio else {
            return with(slide { r, sideways in sideways ? resized(r, handle.x == 0 ? r.width : w, r.height) : resized(r, r.width, handle.y == 0 ? r.height : h) }, in: photo)
        }
        // The direction dragged further decides. The short side keeps its smallest size.
        let wide = handle.x == 0 ? h * ratio : handle.y == 0 ? w : max(w, h * ratio), width = max(wide, min(least * max(ratio, 1), start.width))
        return with(Self.limited(start, resized(start, width, width / ratio), rotationDegrees, photo), in: photo)
    }
}
