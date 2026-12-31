import CoreGraphics

/// What Auto knows about a photo. Only numbers, so every rule in `AutoEdit` can be tested without a photo.
/// Brightness is in stops from middle grey.
struct AutoFacts: Equatable, Sendable {
    /// The darkest and brightest twentieth start here, and half the photo is darker than `middle`.
    var dark = -2.0, middle = 0.0, bright = 1.0
    var hasPerson = false
    var subjects = 0
    /// The part of the photo the subjects cover, 0...1.
    var subjectShare = 0.0
    /// How much brighter the subject is than everything else.
    var subjectLight = 0.0
    /// How much nearer it is, 0...1. Zero when depth is not known.
    var subjectDepth = 0.0
    /// Fine detail around the subject compared with on it. Low when the background is already blurred.
    var backgroundDetail = 1.0
    var focus: CGPoint?
}

/// Auto's rules. The values started from docs/auto-edit-research.md, section 5.3. Those for portraits were then made stronger by eye.
enum AutoEdit {
    enum Kind { case portrait, subject, other }

    static func kind(_ f: AutoFacts) -> Kind {
        guard f.subjects > 0, f.subjectShare > 0.02 else { return .other }
        return f.hasPerson ? .portrait : .subject
    }

    /// The edits with Auto's added. Whatever the user already set or added stays as it is. What Auto added earlier is replaced.
    static func plan(_ f: AutoFacts, for state: EditDocumentState) -> EditDocumentState {
        var s = state
        light(f, &s.globalAdjustments)
        let kind = kind(f)
        guard kind != .other else { return s }

        // Around a small subject the background is most of the picture, so it changes less.
        let isPortrait = kind == .portrait, k = limited(f.subjectShare / 0.15, (isPortrait ? 0.5 : 0.25)...1)
        func add(_ mask: Mask, _ adjustments: LayerAdjustment) {
            if let i = s.localEdits.firstIndex(where: { $0.mask == mask && $0.isAuto == true }) {
                s.localEdits[i] = LocalEdit(id: s.localEdits[i].id, name: s.localEdits[i].name, mask: mask, adjustments: adjustments, isAuto: true)
            } else if !s.localEdits.contains(where: { $0.mask == mask }) {
                s.localEdits.append(LocalEdit(name: mask.title, mask: mask, adjustments: adjustments, isAuto: true))
            }
        }
        if isPortrait {
            // Less light rather than less colour: a background without colour looks grey, not calm.
            add(.background, LayerAdjustment(exposure: -0.75 * k, highlights: -30 * k, temperature: -5 * k, saturation: -4 * k,
                                             shadowGrade: ToneGrade(hue: 0.53, saturation: 0.14 * k)))
            // Lifted most when darker than what is around it, but the further apart the two are, the more a pale rim shows around hair.
            // Little vibrance, or bright clothes lose their texture. No clarity: it makes skin look rough.
            add(.subject, LayerAdjustment(exposure: limited((0.5 - f.subjectLight) * 0.3, 0.1...0.3), contrast: 4, shadows: 10, temperature: 4, vibrance: 4))
        } else {
            add(.background, LayerAdjustment(exposure: -0.35 * k, highlights: -20 * k, temperature: -6 * k, saturation: -12 * k,
                                             shadowGrade: ToneGrade(hue: 0.53, saturation: 0.12 * k)))
            add(.subject, LayerAdjustment(exposure: limited((0.5 - f.subjectLight) * 0.3, 0...0.35), shadows: 10, temperature: 4, vibrance: 6, clarity: 15))
        }
        // With several subjects it would keep only one of them sharp.
        if s.lensBlur == LensBlur(), let focus = f.focus, f.subjects == 1, f.subjectDepth > 0.2, f.backgroundDetail > 0.5 {
            (s.lensBlur.enabled, s.lensBlur.intensity, s.lensBlur.focusPoint) = (true, 30, focus)
        }
        if s.vignette == Vignette() { (s.vignette.enabled, s.vignette.intensity) = (true, (isPortrait ? -28 : -12) * k) }
        return s
    }

    /// Leaves a photo with normal light alone, and otherwise goes half the way.
    private static func light(_ f: AutoFacts, _ a: inout LayerAdjustment) {
        if a.exposure == 0 {
            if f.middle < -1 { a.exposure = limited((-1 - f.middle) / 2, 0...0.7) }
            if f.middle > 1.2 { a.exposure = limited((1.2 - f.middle) / 2, -0.5...0) }
        }
        if a.highlights == 0, f.bright > 1.6 { a.highlights = -15 }
        if a.shadows == 0, f.dark < -3.2 { a.shadows = 12 }
    }

    private static func limited(_ v: Double, _ range: ClosedRange<Double>) -> Double { v.isNaN ? range.lowerBound : min(max(v, range.lowerBound), range.upperBound) }
}
