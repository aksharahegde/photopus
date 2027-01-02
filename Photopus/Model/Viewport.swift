import CoreGraphics

/// Where the photo sits on the canvas. All lengths are in screen pixels, with y pointing up.
/// `photo` is always the size of what is visible, so after cropping.
struct Viewport: Equatable {
    static let marginPoints: CGFloat = 24

    /// Screen pixels per full-size photo pixel. Nil means fit to the window.
    var zoom: CGFloat?
    /// The point of the photo at the middle of the canvas, 0...1.
    var center = CGPoint(x: 0.5, y: 0.5)

    /// For the zoom indicator. `scale` is screen pixels per photo pixel.
    static func percent(_ scale: CGFloat) -> String {
        let p = scale * 100
        return (p < 10 ? String(format: "%.1f", p) : String(Int(p.rounded()))) + "%"
    }

    static func fitScale(photo: CGSize, canvas: CGSize, margin: CGFloat) -> CGFloat {
        max(min((canvas.width - margin * 2) / photo.width, (canvas.height - margin * 2) / photo.height), 0.001)
    }

    func scale(photo: CGSize, canvas: CGSize, margin: CGFloat) -> CGFloat {
        zoom ?? Self.fitScale(photo: photo, canvas: canvas, margin: margin)
    }

    /// The photo's position on the canvas.
    func frame(photo: CGSize, canvas: CGSize, margin: CGFloat) -> CGRect {
        let s = scale(photo: photo, canvas: canvas, margin: margin)
        let c = zoom == nil ? CGPoint(x: 0.5, y: 0.5) : center
        var origin = CGPoint(x: canvas.width / 2 - c.x * photo.width * s, y: canvas.height / 2 - c.y * photo.height * s)
        // At 100%, photo pixels land exactly on screen pixels. Half a pixel off would blur everything.
        if zoom == 1 { origin = CGPoint(x: origin.x.rounded(), y: origin.y.rounded()) }
        return CGRect(origin: origin, size: CGSize(width: photo.width * s, height: photo.height * s))
    }

    /// Zooms while keeping the photo point under `anchor` still.
    mutating func zoom(to newZoom: CGFloat, anchor: CGPoint, photo: CGSize, canvas: CGSize, margin: CGFloat) {
        let old = frame(photo: photo, canvas: canvas, margin: margin)
        let fit = Self.fitScale(photo: photo, canvas: canvas, margin: margin)
        let z = min(max(newZoom, min(fit, 1)), 16)
        let p = CGPoint(x: (anchor.x - old.minX) / old.width, y: (anchor.y - old.minY) / old.height)
        zoom = z <= fit ? nil : z
        center = CGPoint(x: p.x + (canvas.width / 2 - anchor.x) / (photo.width * z),
                         y: p.y + (canvas.height / 2 - anchor.y) / (photo.height * z))
        clamp(photo: photo, canvas: canvas)
    }

    mutating func pan(by delta: CGSize, photo: CGSize, canvas: CGSize) {
        guard let zoom else { return }
        center.x -= delta.width / (photo.width * zoom)
        center.y -= delta.height / (photo.height * zoom)
        clamp(photo: photo, canvas: canvas)
    }

    /// Stops the photo being dragged out of view. A side smaller than the canvas stays centred.
    private mutating func clamp(photo: CGSize, canvas: CGSize) {
        guard let zoom else { center = CGPoint(x: 0.5, y: 0.5); return }
        func limit(_ value: CGFloat, _ length: CGFloat, _ view: CGFloat) -> CGFloat {
            let half = view / (length * zoom) / 2
            return half >= 0.5 ? 0.5 : min(max(value, half), 1 - half)
        }
        center = CGPoint(x: limit(center.x, photo.width, canvas.width), y: limit(center.y, photo.height, canvas.height))
    }
}
