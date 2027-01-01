import CoreGraphics

/// What Auto knows about a photo. Only numbers, so every rule in `AutoEdit` can be tested without a photo.
/// Brightness is in stops from middle grey.
struct AutoFacts: Equatable, Sendable {
    /// The darkest and brightest twentieth start here, and half the photo is darker than `middle`.
    var dark = -2.0, middle = 0.0, bright = 1.0
    /// How noisy the photo is at full size, as standard deviations in stops: in brightness, and in colour. See `AutoFacts.noise(in:)`.
    var noise = 0.0, colourNoise = 0.0
    /// How much hazier the far land is than the near land, 0...1, in the dark channel over the airlight, without sky, water
    /// and faces. And the airlight's brightness, linear. See `AutoFacts.haze(_:width:height:skip:depth:)`.
    var haze = 0.0, airlight = 1.0
    var hasPerson = false
    var subjects = 0
    /// The part of the photo the subjects cover, 0...1.
    var subjectShare = 0.0
    /// How much brighter the subject is than everything else.
    var subjectLight = 0.0
    /// A quarter of the background is brighter than this. White is about 2.5.
    var backgroundLight = 0.0
    /// How much nearer it is, 0...1. Zero when depth is not known.
    var subjectDepth = 0.0
    /// Fine detail around the subject compared with on it. Low when the background is already blurred.
    var backgroundDetail = 1.0
    var focus: CGPoint?
    /// The parts of the photo that are sky, water, and land without buildings, 0...1.
    var sky = 0.0, water = 0.0, nature = 0.0
    /// The colour of the sky: 1 is blue, 0 grey or white, and -1 orange or red.
    var skyBlue = 0.0
    var skyLight = 0.0
    /// Temperature and Tint that would make the light grey, one for each guess in `WhiteLook` that found an answer: edges, greys, bright.
    var whites: [White] = []
    struct White: Equatable, Sendable { var temperature = 0.0, tint = 0.0 }
    /// Faces, as fractions of the uncropped photo with y up, how bright each is on the scale of `middle`, and how many EV
    /// darker the darker half of it is. Up to 3, largest first.
    var faces: [Face] = []
    struct Face: Equatable, Sendable { var box: CGRect, light: Double, shade = 0.0 }
    /// Like `middle`, without faces, sky, water and near white. Nil without faces, or when little else is left.
    var aroundFaces: Double?
    /// Vision's confidence, 0...1, for the labels in `AutoEdit.Scene.labels`.
    var labels: [String: Double] = [:]
    /// The turn that makes the photo level, when two signals agree on it. See `AutoFrame.level`.
    var level: Double?
}

/// Auto's rules. The values started from docs/auto-edit-research.md, section 5.3. Those for portraits and landscapes were then tuned by eye.
enum AutoEdit {
    enum Kind { case portrait, subject, landscape, other }
    enum Sky { case blue, cloud, sunset, night }

    /// Scenes with rules of their own, from docs/phases/phase-17.md.
    enum Scene: CaseIterable {
        case night, snow, food, sunset, document
        static let labels: Set<String> = ["night_sky", "nightclub", "concert", "fireworks", "candle", "snow", "food", "tableware", "sunset_sunrise", "document", "screenshot"]
    }

    static func scenes(_ f: AutoFacts) -> Set<Scene> {
        func sure(_ labels: String...) -> Bool { labels.contains { (f.labels[$0] ?? 0) >= 0.5 } }
        var s = Set<Scene>()
        // Vision rarely calls a floodlit street night, so also: a night sky, or deep shadows and a dark middle with lights in it.
        // Not with a person, which is far more often a backlit portrait that needs its shadows opened, nor under a daylight sky.
        // A daylight sky is also bright: the sky mask can take a floodlit tower at night for blue sky.
        let daylight = f.sky > 0.04 && [.blue, .cloud].contains(sky(f)) && f.skyLight > 0
        let measuredNight = (f.sky > 0.04 && sky(f) == .night) || (f.dark < -4 && f.middle < -1 && f.bright > 0 && !f.hasPerson && !daylight)
        if sure("night_sky", "nightclub", "concert", "fireworks", "candle") || measuredNight { s.insert(.night) }
        if sure("snow") { s.insert(.snow) }
        if sure("food") || (f.labels["tableware"] ?? 0) >= 0.6 { s.insert(.food) }
        if sure("sunset_sunrise") || (f.sky > 0.04 && sky(f) == .sunset) { s.insert(.sunset) }
        if sure("document", "screenshot") { s.insert(.document) }
        return s
    }

    static func kind(_ f: AutoFacts) -> Kind {
        // A page or a screen wants its light fixed, not a blurred background.
        if scenes(f).contains(.document) { return .other }
        let hasSubject = f.subjects > 0 && f.subjectShare > 0.02, open = f.sky + f.water
        if hasSubject, f.hasPerson { return .portrait }
        // A boat on a lake is part of a landscape.
        if hasSubject, open < 0.35 { return .subject }
        return open > 0.1 || f.nature > 0.5 ? .landscape : .other
    }

    static func sky(_ f: AutoFacts) -> Sky {
        f.skyLight < -2.5 ? .night : f.skyBlue > 0.15 ? .blue : f.skyBlue < -0.15 ? .sunset : .cloud
    }

    /// The edits with Auto's added. Whatever the user already set or added stays as it is. What Auto added earlier is replaced.
    static func plan(_ f: AutoFacts, for state: EditDocumentState) -> EditDocumentState {
        var s = state
        let scenes = scenes(f), before = state.globalAdjustments
        light(f, scenes, &s.globalAdjustments)
        var edits = switch kind(f) {
        case .portrait: subject(f, isPortrait: true, &s)
        case .subject: subject(f, isPortrait: false, &s)
        case .landscape: landscape(f, snow: scenes.contains(.snow), &s)
        case .other: [(Mask, LayerAdjustment)]()
        }
        if kind(f) == .portrait, !scenes.contains(.night) { edits += faces(f, in: state) }
        if scenes.contains(.night) {
            // Noise lives in the shadows, and clarity and opened shadows bring it out.
            edits = edits.map { mask, a in var a = a; (a.clarity, a.shadows) = (0, min(a.shadows, 0)); return (mask, a) }
            if before.clarity == 0 { s.globalAdjustments.clarity = 0 }
        }
        if scenes.contains(.food) {
            // Food looks better warm, so a little on top of any white balance.
            if before.temperature == 0, before.tint == 0 { s.globalAdjustments.temperature += 4 }
            if before.vibrance == 0 { s.globalAdjustments.vibrance += 8 }
        }
        if before.noiseReduction == 0 { s.globalAdjustments.noiseReduction = noiseReduction(f, night: scenes.contains(.night)) }
        if before.dehaze == 0 {
            let amount = dehaze(f, scenes)
            s.globalAdjustments.dehaze = amount
            // Taking the airlight out darkens the photo, so the middle goes back to where the light rule put it.
            if amount > 0, before.exposure == 0 { s.globalAdjustments.exposure += (dehazeDrop(f, amount: amount) * 100).rounded() / 100 }
        }
        for (mask, adjustments) in edits {
            if let i = s.localEdits.firstIndex(where: { $0.mask == mask && $0.isAuto == true }) {
                s.localEdits[i] = LocalEdit(id: s.localEdits[i].id, name: s.localEdits[i].name, mask: mask, adjustments: adjustments, isAuto: true)
            } else if !s.localEdits.contains(where: { $0.mask == mask }) {
                // Auto's only gradients are on faces: "Face", "Face 2".
                let name = if case .radialGradient = mask { (1...).lazy.map { $0 == 1 ? "Face" : "Face \($0)" }.first { n in !s.localEdits.contains { $0.name == n } }! } else { mask.title }
                s.localEdits.append(LocalEdit(name: name, mask: mask, adjustments: adjustments, isAuto: true))
            }
        }
        // From when Auto saw another kind of photo in it.
        s.localEdits.removeAll { edit in edit.isAuto == true && !edits.contains { $0.0 == edit.mask } }
        return s
    }

    /// How much to darken around the subject, 0...1. White and pale backgrounds turn a dirty grey, so not those.
    private static func darkening(_ f: AutoFacts) -> Double {
        [.portrait, .subject].contains(kind(f)) ? limited((1.8 - f.backgroundLight) / 0.8, 0...1) : 1
    }

    /// Changes the effects, and returns the edits for the list.
    private static func subject(_ f: AutoFacts, isPortrait: Bool, _ s: inout EditDocumentState) -> [(Mask, LayerAdjustment)] {
        // Around a small subject the background is most of the picture, so it changes less.
        let k = limited(f.subjectShare / 0.15, (isPortrait ? 0.5 : 0.25)...1) * darkening(f)
        var edits: [(Mask, LayerAdjustment)] = []
        if isPortrait {
            // Less light rather than less colour: a background without colour looks grey, not calm.
            edits.append((.background, LayerAdjustment(exposure: -0.75 * k, highlights: -30 * k, temperature: -5 * k, saturation: -4 * k,
                                                       shadowGrade: ToneGrade(hue: 0.53, saturation: 0.14 * k))))
            // Lifted most when darker than what is around it, but the further apart the two are, the more a pale rim shows around hair.
            // Little vibrance, or bright clothes lose their texture. No clarity: it makes skin look rough.
            edits.append((.subject, LayerAdjustment(exposure: limited((0.5 - f.subjectLight) * 0.3, 0.1...0.3), contrast: 4, shadows: 10, temperature: 4, vibrance: 4)))
        } else {
            edits.append((.background, LayerAdjustment(exposure: -0.35 * k, highlights: -20 * k, temperature: -6 * k, saturation: -12 * k,
                                                       shadowGrade: ToneGrade(hue: 0.53, saturation: 0.12 * k))))
            edits.append((.subject, LayerAdjustment(exposure: limited((0.5 - f.subjectLight) * 0.3, 0...0.35), shadows: 10, temperature: 4, vibrance: 6, clarity: 15)))
        }
        // With several subjects it would keep only one of them sharp.
        if s.lensBlur == LensBlur(), let focus = f.focus, f.subjects == 1, f.subjectDepth > 0.2, f.backgroundDetail > 0.5 {
            (s.lensBlur.enabled, s.lensBlur.intensity, s.lensBlur.focusPoint) = (true, 30, focus)
        }
        if k > 0, s.vignette == Vignette() { (s.vignette.enabled, s.vignette.intensity) = (true, (isPortrait ? -28 : -12) * k) }
        return k > 0 ? edits : edits.filter { $0.0 != .background }
    }

    /// Dodges a face in shadow, from docs/phases/phase-18.md. Brightness alone cannot tell less light from darker skin, so
    /// either the same skin is compared with itself (a shadow across the face, 1 EV), or the face is darker than the darkest
    /// skin would be in the light around it (3 EV below it, and that light counts as no brighter than middle grey, so a
    /// white wall does not make dark skin look shaded). Evenly lit faces in daylight measured down to −2.66 EV
    /// (docs/phases/phase-23.md), so 3 leaves room. A face evenly in shade is the Subject edit's.
    static func faces(_ f: AutoFacts, in state: EditDocumentState) -> [(Mask, LayerAdjustment)] {
        guard let source = state.source, source.width > 0, source.height > 0 else { return [] }
        let photo = CGSize(width: source.width, height: source.height), long = max(photo.width, photo.height)
        let crop = state.crop.pixels(in: photo), seen = CGRect(x: crop.minX / photo.width, y: crop.minY / photo.height, width: crop.width / photo.width, height: crop.height / photo.height)
        let theirs = state.localEdits.compactMap { edit -> CGPoint? in
            guard edit.isAuto != true, case .radialGradient(let center, _, _, _, _) = edit.mask else { return nil }
            return center
        }
        return f.faces.compactMap { face in
            let excess = max(face.shade - 1, min(f.aroundFaces ?? f.middle, 0) - 3 - face.light)
            guard excess >= 0.2, excess.isFinite, face.box.width.isFinite, face.box.height.isFinite, face.box.intersects(seen),
                  !theirs.contains(where: face.box.contains) else { return nil }
            let radii = CGSize(width: face.box.width * photo.width / long * 0.7, height: face.box.height * photo.height / long * 0.9)
            let mask = Mask.radialGradient(center: CGPoint(x: face.box.midX, y: face.box.midY), radii: radii, rotation: 0, feather: 0.6, inverted: false)
            // Shadows works on dark tones, so it grows with the shadow rather than starting at full strength.
            return (mask, LayerAdjustment(exposure: (limited(excess / 2, 0...0.4) * 100).rounded() / 100, shadows: (12 * min(excess / 0.8, 1)).rounded()))
        }
    }

    /// Cool sky and water against warm land. More colour rather than less light: a sky that only gets darker looks dull.
    private static func landscape(_ f: AutoFacts, snow: Bool, _ s: inout EditDocumentState) -> [(Mask, LayerAdjustment)] {
        let hasSky = f.sky > 0.04, hasWater = f.water > 0.04, sky = sky(f), isSunset = hasSky && sky == .sunset
        // Land and the whole photo hold any people in it, and skin pushed towards orange or teal is the first thing people notice.
        // Snow turns yellow with any warmth, so it gets none.
        let skin = f.hasPerson ? 0.5 : 1, warm = ToneGrade(hue: 0.11, saturation: snow ? 0 : 0.1 * skin), cool = ToneGrade(hue: 0.53, saturation: 0.1 * skin)
        var edits: [(Mask, LayerAdjustment)] = []
        if hasSky {
            switch sky {
            case .blue: edits.append((.sky, LayerAdjustment(exposure: -0.2, contrast: 8, highlights: -15, vibrance: 30, clarity: 8)))
            case .cloud: edits.append((.sky, LayerAdjustment(exposure: -0.15, contrast: 18, highlights: -25, clarity: 15)))
            case .sunset: edits.append((.sky, LayerAdjustment(exposure: -0.15, contrast: 8, highlights: -15, temperature: 8, vibrance: 20)))
            case .night: break // more contrast would only bring out noise
            }
        }
        if hasWater { edits.append((.water, LayerAdjustment(contrast: 14, vibrance: 22, shadowGrade: isSunset ? ToneGrade() : ToneGrade(hue: 0.53, saturation: 0.1), clarity: 14))) }
        if hasSky || hasWater {
            if 1 - f.sky - f.water > 0.04 {
                edits.append((.land, LayerAdjustment(exposure: 0.1, contrast: 6, shadows: 18, temperature: snow ? 0 : 6 * skin, vibrance: 20, highlightGrade: warm, clarity: 14)))
            }
        } else {
            // Only land, so two tones on the whole photo instead of areas.
            for (part, value) in [(\LayerAdjustment.contrast, 6.0), (\.vibrance, 16), (\.clarity, 10)] where s.globalAdjustments[keyPath: part] == 0 { s.globalAdjustments[keyPath: part] = value }
            if s.globalAdjustments.shadowGrade == ToneGrade() { s.globalAdjustments.shadowGrade = cool }
            if s.globalAdjustments.highlightGrade == ToneGrade() { s.globalAdjustments.highlightGrade = warm }
        }
        if s.vignette == Vignette() { (s.vignette.enabled, s.vignette.intensity) = (true, -12) }
        return edits
    }

    /// Leaves a photo with normal light alone, and otherwise goes half the way. Snow and pages are meant to be bright, and night dark.
    private static func light(_ f: AutoFacts, _ scenes: Set<Scene>, _ a: inout LayerAdjustment) {
        let night = scenes.contains(.night)
        if a.exposure == 0 {
            if scenes.contains(.snow), !night {
                // A camera makes snow grey. Photographers add +0.7 to +2 stops.
                if f.middle < 1 { a.exposure = limited((1 - f.middle) / 2, 0...0.7) }
            } else {
                if f.middle < -1 { a.exposure = limited((-1 - f.middle) / 2, 0...(night ? 0.2 : 0.7)) }
                // A page is meant to be white.
                if f.middle > 1.2, !scenes.contains(.document) { a.exposure = limited((1.2 - f.middle) / 2, -0.5...0) * darkening(f) }
            }
        }
        if a.highlights == 0, f.bright > 1.6, !scenes.contains(.document) { a.highlights = -15 * darkening(f) }
        if a.shadows == 0, f.dark < -3.2, !night { a.shadows = 12 }
        // At night the two guesses rarely agree, so the colour of the lights stays; a lamp-lit room still loses its cast.
        if a.temperature == 0, a.tint == 0, let white = white(f) { (a.temperature, a.tint) = (white.temperature, white.tint) }
    }

    /// From docs/phases/phase-22.md. Only for a sensor's noise, which is speckled with colour: texture (fabric, paper,
    /// leaves) is brightness alone, and a camera that already cleaned its JPEG leaves little colour noise. On the test photos
    /// clean ones read at most 0.016 in colour, and noisy ones 0.05 and up. Then as strong as the noise, at most 80.
    static func noiseReduction(_ f: AutoFacts, night: Bool) -> Double {
        guard f.colourNoise >= 0.02, f.noise.isFinite, f.colourNoise.isFinite else { return 0 }
        return limited(15 + max(f.noise, f.colourNoise / 2) * 150 + (night ? 10 : 0), 0...80).rounded()
    }

    /// From docs/phases/phase-26.md. Only where the far land is clearly hazier than the near land, and never on faces (it
    /// makes skin hard), at night (it brings out noise), on snow (white looks like haze to the dark channel) or on pages.
    /// Half at sunset, where the glow in the air is the point. The 11 test photos read at most 0.18, and hazy ones 0.21
    /// to 0.34. From 25 at the threshold to 60 from about 0.3: 30 is hardly visible, 60 looks right, 100 goes garish.
    static let hazeFrom = 0.2
    static func dehaze(_ f: AutoFacts, _ scenes: Set<Scene>) -> Double {
        guard [.landscape, .other].contains(kind(f)), scenes.isDisjoint(with: [.night, .snow, .document]),
              f.haze.isFinite, f.haze >= hazeFrom else { return 0 }
        return (limited(25 + (f.haze - hazeFrom) * 350, 0...60) * (scenes.contains(.sunset) ? 0.5 : 1)).rounded()
    }

    /// How many EV darker the middle of the photo gets from `amount` of Dehaze, at most 0.5. The same sum as the
    /// `dehaze` kernel, for a pixel of the middle brightness with the land's haze.
    static func dehazeDrop(_ f: AutoFacts, amount: Double) -> Double {
        let m = 0.18 * exp2(f.middle), a = max(f.airlight, 1e-3), t = max(1 - 0.95 * amount / 100 * limited(f.haze, 0...1), 0.1)
        let after = (m - a) / t + a
        guard m.isFinite, after.isFinite else { return 0 }
        return after <= 0 ? 0.5 : limited(log2(m / after), 0...0.5)
    }

    /// Part of an Auto, from docs/phases/phase-20.md: every slider and effect Auto moved goes `amount` of the way from
    /// `before` to `full`. Auto's new local edits fade in by opacity. Straightening stays: it corrects rather than looks.
    static func blend(_ before: EditDocumentState, _ full: EditDocumentState, amount: Double) -> EditDocumentState {
        let k = amount.isNaN ? 1 : min(max(amount, 0), 1)
        func mix(_ a: Double, _ b: Double) -> Double { a + k * (b - a) }
        func mix(_ a: ToneGrade, _ b: ToneGrade) -> ToneGrade { ToneGrade(hue: b.isNeutral || k == 0 ? a.hue : b.hue, saturation: mix(a.saturation, b.saturation), luminance: mix(a.luminance, b.luminance)) }
        func mix(_ a: LayerAdjustment, _ b: LayerAdjustment) -> LayerAdjustment {
            var m = b
            for p in LayerAdjustment.sliders { m[keyPath: p] = mix(a[keyPath: p], b[keyPath: p]) }
            (m.shadowGrade, m.midtoneGrade, m.highlightGrade) = (mix(a.shadowGrade, b.shadowGrade), mix(a.midtoneGrade, b.midtoneGrade), mix(a.highlightGrade, b.highlightGrade))
            return m
        }
        var s = full
        s.globalAdjustments = mix(before.globalAdjustments, full.globalAdjustments)
        for i in s.localEdits.indices where s.localEdits[i].isAuto == true {
            if let old = before.localEdits.first(where: { $0.id == s.localEdits[i].id }) {
                // Auto rebuilds the edits it keeps, so your opacity and on/off come back from before.
                s.localEdits[i].adjustments = mix(old.adjustments, s.localEdits[i].adjustments)
                s.localEdits[i].opacity = mix(old.opacity, s.localEdits[i].opacity)
                if k == 0 { s.localEdits[i].isEnabled = old.isEnabled }
            } else {
                s.localEdits[i].opacity *= k
            }
        }
        // The ones this Auto removed fade back out.
        if k < 1 {
            for (i, old) in before.localEdits.enumerated() where old.isAuto == true && !s.localEdits.contains(where: { $0.id == old.id }) {
                var edit = old
                edit.opacity *= 1 - k
                s.localEdits.insert(edit, at: min(i, s.localEdits.count))
            }
        }
        if k == 0 {
            (s.vignette, s.lensBlur) = (before.vignette, before.lensBlur)
        } else {
            if full.vignette.enabled { s.vignette.intensity = mix(before.vignette.enabled ? before.vignette.intensity : 0, full.vignette.intensity) }
            if full.lensBlur.enabled { s.lensBlur.intensity = mix(before.lensBlur.enabled ? before.lensBlur.intensity : 0, full.lensBlur.intensity) }
        }
        return s
    }

    /// A guess past 30 on either slider has mistaken the scene's colour for the light's on both.
    static func isLikely(_ guess: AutoFacts.White) -> Bool { abs(guess.temperature) <= 30 && abs(guess.tint) <= 30 }

    /// The white balance Auto sets: only where all three guesses in `WhiteLook` agree, and three quarters of the smallest.
    /// On the test photos a guess past 30 was the scene's own colour (leaves, a blue boat, a lake), not the light's,
    /// so a big guess means "don't know", and doing nothing is the safe answer. A sunset is never cooled or tinted: its colour is the point.
    /// Three rather than two since Phase 24: on 100 CC0 photos it moved 15 balanced photos rather than 26 and made 25 casts
    /// worse rather than 41, for acting on 100 casts of 300 rather than 121.
    // ponytail: three hand-made guesses and a band; a learned estimator (FFCC) would act on more photos.
    static func white(_ f: AutoFacts) -> AutoFacts.White? {
        guard f.whites.count == 3, f.whites.allSatisfy(isLikely) else { return nil }
        func agreed(_ values: [Double], smallest: Double, largest: Double) -> Double {
            guard values.allSatisfy({ $0 > 0 }) || values.allSatisfy({ $0 < 0 }) else { return 0 }
            let v = 0.75 * values.map(abs).min()!
            return v < smallest ? 0 : (values[0] > 0 ? 1 : -1) * min(v, largest)
        }
        var t = agreed(f.whites.map(\.temperature), smallest: 3, largest: 15)
        var n = agreed(f.whites.map(\.tint), smallest: 6, largest: 10)
        if scenes(f).contains(.sunset) { (t, n) = (max(t, 0), 0) }
        return t == 0 && n == 0 ? nil : AutoFacts.White(temperature: (t * 10).rounded() / 10, tint: (n * 10).rounded() / 10)
    }

    private static func limited(_ v: Double, _ range: ClosedRange<Double>) -> Double { v.isNaN ? range.lowerBound : min(max(v, range.lowerBound), range.upperBound) }
}
