import CoreGraphics

extension Monochrome {
    /// A style is only a set of slider values.
    private static let styles: [Preset: Monochrome] = [
        .clean: Monochrome(preset: .clean),
        .noir: Monochrome(preset: .noir, redWeight: 0.45, greenWeight: 0.35, blueWeight: -0.15, contrast: 60),
        .tonal: Monochrome(preset: .tonal, redWeight: 0.3, greenWeight: 0.6, blueWeight: 0.1, contrast: -30),
        .silver: Monochrome(preset: .silver, redWeight: 0.15, greenWeight: 0.6, blueWeight: 0.25, contrast: 25, tintHue: 0.6, tintIntensity: 4),
        .sepia: Monochrome(preset: .sepia, redWeight: 0.35, greenWeight: 0.55, blueWeight: 0.1, contrast: 5, tintHue: 0.09, tintIntensity: 35),
    ]

    var style: Monochrome { Self.styles[preset] ?? Monochrome() }

    /// The style stays known after a slider moves, so a double-click can return to its value.
    var shown: Preset {
        var plain = style
        plain.enabled = enabled
        return plain == self ? preset : .custom
    }

    mutating func choose(_ preset: Preset) {
        guard var new = Self.styles[preset] else { return }
        new.enabled = enabled
        self = new
    }

    // For sliders.
    var redPercent: Double { get { redWeight * 100 } set { redWeight = newValue / 100 } }
    var greenPercent: Double { get { greenWeight * 100 } set { greenWeight = newValue / 100 } }
    var bluePercent: Double { get { blueWeight * 100 } set { blueWeight = newValue / 100 } }
    var hueDegrees: Double { get { tintHue * 360 } set { tintHue = newValue / 360 } }
}

extension Editor {
    func turnMonochrome(on: Bool) { change(on ? "Turn On Black & White" : "Turn Off Black & White") { $0.monochrome.enabled = on } }

    func chooseStyle(_ preset: Monochrome.Preset) { change("Style") { $0.monochrome.choose(preset) } }

    /// The first time starts with a gentle darkening.
    func turnVignette(on: Bool) {
        change(on ? "Turn On Vignette" : "Turn Off Vignette") {
            $0.vignette.enabled = on
            if on, $0.vignette.intensity == 0 { $0.vignette.intensity = -30 }
        }
    }

    /// `p` is in the canvas. Follow with `commit`.
    func moveVignette(to p: CGPoint, _ map: CanvasMap) {
        func offset(_ v: CGFloat) -> CGFloat { min(max(v, -0.5), 0.5) }
        let f = map.frame
        update { $0.vignette.centerOffset = CGPoint(x: offset((p.x - f.midX) / f.width), y: offset((f.midY - p.y) / f.height)) }
    }

    func vignetteCenter(_ map: CanvasMap) -> CGPoint {
        let o = state.vignette.centerOffset, f = map.frame
        return CGPoint(x: f.midX + o.x * f.width, y: f.midY - o.y * f.height)
    }
}
