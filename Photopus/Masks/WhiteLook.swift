import CoreImage

/// Auto's white balance, from docs/phases/phase-15.md and phase-24.md: three guesses at the colour of the light, then the sliders solved through the app's own filter.
/// Each guess is fooled by different photos, so Auto acts only when all three agree (`AutoEdit.white`).
/// Each gives the colour of the light as log(red / green) and log(blue / green): zero for grey. `pixels` are linear RGBA; `skip` marks pixels to leave out.
enum WhiteLook {
    /// Gray edge (van de Weijer 2007): the edges of a scene average to grey, so their colour is the light's.
    /// Fooled by a scene of one colour, such as a yellow flower among leaves.
    static func edges(_ pixels: [Float], width: Int, height: Int, skip: [Bool]) -> (u: Double, v: Double)? {
        guard width > 2, height > 2, pixels.count == width * height * 4, skip.count == width * height else { return nil }
        // Clipped pixels have lost their colour, and nearly black ones are mostly noise.
        let usable = (0..<width * height).map { i in
            let (r, g, b) = (pixels[i * 4], pixels[i * 4 + 1], pixels[i * 4 + 2])
            return !skip[i] && max(r, g, b) < 0.95 && 0.2126 * r + 0.7152 * g + 0.0722 * b > 0.01
        }
        var sums = [0.0, 0.0, 0.0], count = 0
        for y in 1..<height - 1 { for x in 1..<width - 1 {
            let i = y * width + x
            guard usable[i], usable[i + 1], usable[i - 1], usable[i + width], usable[i - width] else { continue }
            for c in 0..<3 {
                let dx = Double(pixels[(i + 1) * 4 + c] - pixels[(i - 1) * 4 + c]), dy = Double(pixels[(i + width) * 4 + c] - pixels[(i - width) * 4 + c])
                let square = dx * dx + dy * dy
                sums[c] += square * square * square // |gradient| to the 6th: the Minkowski norm, p = 6
            }
            count += 1
        }}
        guard count >= 200, sums.allSatisfy({ $0 > 0 }) else { return nil }
        let e = sums.map { pow($0, 1.0 / 6) }
        return (log(e[0] / e[1]), log(e[2] / e[1]))
    }

    /// The pixels that are nearly grey: walls, clouds, roads, clothes. A cast moves them all the same way.
    /// Fooled when the nearly grey things are not grey, such as a blue boat or a warm wall. Nil when too little is nearly grey.
    static func greys(_ pixels: [Float], width: Int, height: Int, skip: [Bool]) -> (u: Double, v: Double)? {
        guard width > 0, height > 0, pixels.count == width * height * 4, skip.count == width * height else { return nil }
        var colours: [(u: Double, v: Double, weight: Double)] = []
        for i in 0..<width * height where !skip[i] {
            let (r, g, b) = (Double(pixels[i * 4]), Double(pixels[i * 4 + 1]), Double(pixels[i * 4 + 2]))
            let luma = 0.2126 * r + 0.7152 * g + 0.0722 * b
            // Clipped pixels have lost their colour, and nearly black ones are mostly noise.
            guard max(r, g, b) < 0.95, luma > 0.02, min(r, g, b) > 1e-4, luma.isFinite else { continue }
            colours.append((log(r / g), log(b / g), luma.squareRoot()))
        }
        guard colours.count >= 100 else { return nil }
        // Start around grey, then follow the grey pixels as the window narrows.
        var centre = (u: 0.0, v: 0.0)
        for radius in [0.3, 0.2, 0.12, 0.12] {
            let near = colours.filter { hypot($0.u - centre.u, $0.v - centre.v) < radius }, total = near.reduce(0) { $0 + $1.weight }
            guard Double(near.count) >= 0.03 * Double(colours.count), total > 0 else { return nil }
            centre = (near.reduce(0) { $0 + $1.u * $1.weight } / total, near.reduce(0) { $0 + $1.v * $1.weight } / total)
        }
        return centre
    }

    /// The brightest things are nearly white (shades of grey, p = 16: close to white patch, but not one pixel's noise).
    /// On 600 CC0 photos from Wikimedia Commons this was the best single guess, better than gray edge; a learned mix of eight such
    /// guesses did better there but not on other photos (docs/phases/phase-24.md). Balanced photos' bright parts lean a little warm,
    /// by the mean over those 600, so that lean is taken off.
    /// Fooled when the brightest things have a colour: a sunset sky, a lamp, a yellow wall filling the frame.
    static func bright(_ pixels: [Float], width: Int, height: Int, skip: [Bool]) -> (u: Double, v: Double)? {
        guard width > 0, height > 0, pixels.count == width * height * 4, skip.count == width * height else { return nil }
        var sums = [0.0, 0.0, 0.0], count = 0
        for i in 0..<width * height where !skip[i] {
            let (r, g, b) = (pixels[i * 4], pixels[i * 4 + 1], pixels[i * 4 + 2])
            // Clipped pixels have lost their colour, and nearly black ones are mostly noise.
            guard max(r, g, b) < 0.95, 0.2126 * r + 0.7152 * g + 0.0722 * b > 0.01 else { continue }
            for c in 0..<3 { sums[c] += pow(Double(pixels[i * 4 + c]), 16) }
            count += 1
        }
        guard count >= 200, sums.allSatisfy({ $0 > 0 && $0.isFinite }) else { return nil }
        let e = sums.map { pow($0, 1.0 / 16) }
        return (log(e[0] / e[1]) - 0.029, log(e[2] / e[1]) + 0.018)
    }

    /// The Temperature and Tint that make the light grey. `light` measures the picture with those sliders applied.
    /// Newton's method with slopes measured on the picture, because the filter is not linear in the sliders.
    static func neutral(_ light: (_ temperature: Double, _ tint: Double) -> (u: Double, v: Double)?) -> (temperature: Double, tint: Double)? {
        var (t, n) = (0.0, 0.0), step = 4.0
        for _ in 0..<4 {
            guard let f = light(t, n) else { return nil }
            if hypot(f.u, f.v) < 1e-3 { break }
            guard let a = light(t + step, n), let b = light(t, n + step) else { return nil }
            let (j11, j21, j12, j22) = ((a.u - f.u) / step, (a.v - f.v) / step, (b.u - f.u) / step, (b.v - f.v) / step), det = j11 * j22 - j12 * j21
            guard abs(det) > 1e-12 else { return nil }
            (t, n) = (t - (j22 * f.u - j12 * f.v) / det, n - (j11 * f.v - j21 * f.u) / det)
            // Past the sliders' range: the scene's colour, not a cast. Stop rather than measure more.
            guard abs(t) <= 60, abs(n) <= 60 else { return nil }
            step = 2
        }
        // Not there after four steps: no answer rather than a wrong one.
        guard let f = light(t, n), hypot(f.u, f.v) < 0.02 else { return nil }
        return (t, n)
    }
}
