import CoreImage

extension Mask {
    /// Draws a gradient for a photo of any size. Nil for masks that are not gradients.
    ///
    /// Points are fractions of the uncropped photo, from its bottom left. Radii are fractions of its long edge,
    /// so an ellipse keeps its shape when it turns. Feather is 0...1.
    func gradient(in extent: CGRect) -> CIImage? {
        func pixel(_ p: CGPoint) -> CIVector { CIVector(x: extent.minX + p.x * extent.width, y: extent.minY + p.y * extent.height) }
        switch self {
        case .linearGradient(let start, let end, let feather):
            let a = pixel(start), b = pixel(end), length = max(hypot(b.x - a.x, b.y - a.y), 0.001)
            let soft = max(length * feather, 1) // one pixel keeps a hard edge from looking jagged
            return Kernels.linearMask.apply(extent: extent, arguments: [
                CIVector(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), CIVector(x: (b.x - a.x) / length / soft, y: (b.y - a.y) / length / soft)])
        case .radialGradient(let center, let radii, let rotation, let feather, let inverted):
            let long = max(extent.width, extent.height), angle = rotation * .pi / 180
            let rx = max(radii.width * long, 0.5), ry = max(radii.height * long, 0.5)
            return Kernels.radialMask.apply(extent: extent, arguments: [
                pixel(center), CIVector(x: rx, y: ry), CIVector(x: cos(angle), y: sin(angle)),
                Float(min(1 - feather, 1 - 1 / max(rx, ry, 2))), Float(inverted ? 1 : 0)])
        case .subject, .background, .sky, .water, .land, .plants, .buildings, .ground, .brush: return nil
        }
    }
}
