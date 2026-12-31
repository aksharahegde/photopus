import CoreGraphics

/// Converts between points in the canvas view (y down) and points of the uncropped photo (fractions, y up).
/// Everything drawn over the photo uses this, so crop and rotation are handled in one place.
struct CanvasMap: Equatable {
    /// The uncropped photo, in pixels.
    var photo: CGSize
    /// Where the visible photo sits in the view, in points with y down.
    var frame: CGRect
    var crop = Crop()

    init(photo: CGSize, frame: CGRect, crop: Crop = Crop()) {
        (self.photo, self.frame, self.crop) = (photo, frame, crop)
    }

    init(photo: CGSize, viewport: Viewport, view: CGSize) {
        let f = viewport.frame(photo: photo, canvas: view, margin: Viewport.marginPoints)
        self.init(photo: photo, frame: CGRect(x: f.minX, y: view.height - f.maxY, width: f.width, height: f.height))
    }

    /// The photo turns around its centre, then the crop is cut out of it.
    private var toView: CGAffineTransform {
        let r = crop.normalizedRect
        return CGAffineTransform(scaleX: photo.width, y: photo.height)
            .concatenating(.init(translationX: -photo.width / 2, y: -photo.height / 2))
            .concatenating(.init(rotationAngle: crop.rotationDegrees * .pi / 180))
            .concatenating(.init(translationX: photo.width / 2 - r.minX * photo.width, y: photo.height / 2 - r.minY * photo.height))
            .concatenating(.init(scaleX: frame.width / (r.width * photo.width), y: -frame.height / (r.height * photo.height)))
            .concatenating(.init(translationX: frame.minX, y: frame.maxY))
    }

    func view(_ p: CGPoint) -> CGPoint { p.applying(toView) }
    func source(_ p: CGPoint) -> CGPoint { p.applying(toView.inverted()) }

    /// Points on screen per fraction of the photo's long edge, for radii.
    var longEdge: CGFloat { max(photo.width, photo.height) * frame.width / (crop.normalizedRect.width * photo.width) }
    /// How far the photo is turned on screen, in degrees anticlockwise.
    var turn: Double { crop.rotationDegrees }
}
