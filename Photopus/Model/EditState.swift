import Foundation

/// Everything that describes an edit. A plain value, so undo, saving and tests stay simple.
struct EditDocumentState: Codable, Equatable, Sendable {
    static let currentSchemaVersion = 1
    /// Files say 2 only if an edit uses Sky, Water or Land, 3 only if one uses Noise Reduction, 4 only if one uses
    /// Dehaze, and 5 only if one uses Plants, Buildings or Ground, so older versions still open all others, and refuse rather than drop what they can't show. See `Sidecar.save`.
    static let newestSchemaVersion = 5

    var schemaVersion = currentSchemaVersion
    var source: SourceInfo?
    var dynamicRange = DynamicRange.sdr
    var globalAdjustments = LayerAdjustment()
    var localEdits: [LocalEdit] = []
    var lensBlur = LensBlur()
    var monochrome = Monochrome()
    var vignette = Vignette()
    var crop = Crop()

    /// Added haze follows the depth map, so it is found first. Only edits that are drawn count.
    var addsHaze: Bool {
        globalAdjustments.dehaze < 0 || localEdits.contains { $0.isEnabled && $0.opacity > 0 && $0.adjustments.dehaze < 0 }
    }
}

enum DynamicRange: String, Codable, Sendable { case sdr, hdr }

struct SourceInfo: Codable, Equatable, Sendable {
    var fingerprint: String
    var width: Int
    var height: Int
    var colorSpace: String?
    var hasEmbeddedDepth = false
    /// Everywhere the photo has been, the latest last, and its number on disk. Only in the saved file, so moving a photo never counts as an edit.
    var places: [String]?
    var fileNumber: UInt64?
}

/// Exposure is in stops. Sharpening is 0...100. Everything else is -100...100. Zero is neutral.
struct LayerAdjustment: Codable, Equatable, Sendable {
    var exposure = 0.0
    var contrast = 0.0
    var highlights = 0.0
    var shadows = 0.0
    var whites = 0.0
    var blacks = 0.0
    var temperature = 0.0
    var tint = 0.0
    var saturation = 0.0
    var vibrance = 0.0
    var shadowGrade = ToneGrade()
    var midtoneGrade = ToneGrade()
    var highlightGrade = ToneGrade()
    var clarity = 0.0
    var sharpening = 0.0
    /// Stored only when not 0, so files without it stay as they were. Read `noiseReduction`.
    /// Internal rather than private, which would make the memberwise init private too.
    var denoise: Double?
    /// 0...100.
    var noiseReduction: Double {
        get { denoise ?? 0 }
        set { denoise = newValue == 0 ? nil : newValue }
    }
    /// Stored only when not 0, like `denoise`. Read `dehaze`.
    var haze: Double?
    /// -100...100. Negative adds haze.
    var dehaze: Double {
        get { haze ?? 0 }
        set { haze = newValue == 0 ? nil : newValue }
    }
}

extension LayerAdjustment {
    /// Every slider, without the wheels.
    nonisolated(unsafe) static let sliders: [WritableKeyPath<LayerAdjustment, Double>] = [
        \.exposure, \.contrast, \.highlights, \.shadows, \.whites, \.blacks, \.temperature, \.tint, \.saturation, \.vibrance, \.clarity, \.dehaze, \.sharpening, \.noiseReduction,
    ]
}

/// One colour wheel. Hue is 0...1 around the wheel, saturation 0...1, luminance -100...100.
struct ToneGrade: Codable, Equatable, Sendable {
    var hue = 0.0
    var saturation = 0.0
    var luminance = 0.0

    var isNeutral: Bool { saturation == 0 && luminance == 0 }
}

struct LocalEdit: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var name: String
    var isEnabled = true
    var opacity = 1.0
    /// Moving or reshaping it makes it the user's, so Auto no longer replaces it.
    var mask: Mask { didSet { if mask != oldValue { isAuto = nil } } }
    var adjustments = LayerAdjustment()
    /// Made by Auto, which replaces it when used again. Optional, because older files do not have it.
    var isAuto: Bool?
}

/// All geometry is relative to the uncropped photo: points from its bottom left as fractions of width and height,
/// radii as fractions of the long edge, rotation in degrees anticlockwise, feather 0...1.
enum Mask: Codable, Equatable, Sendable {
    case subject
    case background
    case sky
    case water
    /// Everything that is neither. Only Auto makes these.
    case land
    /// Parts of the land. See docs/phases/phase-30.md.
    case plants, buildings, ground
    case brush(strokes: [BrushStroke])
    case linearGradient(start: CGPoint, end: CGPoint, feather: Double)
    case radialGradient(center: CGPoint, radii: CGSize, rotation: Double, feather: Double, inverted: Bool)
}

struct BrushStroke: Codable, Equatable, Sendable {
    enum Mode: String, Codable, Sendable { case paint, erase }

    var points: [CGPoint]
    /// Width of the brush, as a fraction of the image's long edge.
    var size: Double
    var hardness: Double
    var opacity: Double
    var mode = Mode.paint
}

struct LensBlur: Codable, Equatable, Sendable {
    enum Mode: String, Codable, Sendable { case auto, radial, linear }

    var enabled = false
    var mode = Mode.auto
    var intensity = 0.0
    var focusPoint = CGPoint(x: 0.5, y: 0.5)
    /// Radial or linear geometry for the manual modes.
    var manualGeometry: Mask?
    var falloff = 50.0
    var highlightBoost = 0.0
}

struct Monochrome: Codable, Equatable, Sendable {
    enum Preset: String, Codable, Sendable { case clean, noir, tonal, silver, sepia, custom }

    var enabled = false
    var preset = Preset.clean
    var redWeight = 0.2290
    var greenWeight = 0.6917
    var blueWeight = 0.0793
    var contrast = 0.0
    var tintHue = 0.0
    var tintIntensity = 0.0
}

struct Vignette: Codable, Equatable, Sendable {
    var enabled = false
    var intensity = 0.0
    var radius = 50.0
    var falloff = 50.0
    var centerOffset = CGPoint.zero
}

struct Crop: Codable, Equatable, Sendable {
    var normalizedRect = CGRect(x: 0, y: 0, width: 1, height: 1)
    var rotationDegrees = 0.0
    var aspectRatioPreset: String?
}

// MARK: Values from files

/// An edits file can come from someone else, along with a photo. Extreme numbers could crash the app or freeze the
/// graphics chip, so everything is brought back to what the app itself can make. `Crop.checked` does the crop.
extension EditDocumentState {
    /// Far more than anyone needs. Beyond this, drawing would fail.
    static let mostEdits = 1000

    var checked: EditDocumentState {
        var s = self, ids = Set<UUID>()
        s.globalAdjustments = globalAdjustments.checked
        s.localEdits = localEdits.map { edit in
            var e = edit
            if !ids.insert(e.id).inserted { e.id = UUID() }
            e.name = String(e.name.prefix(1000))
            (e.opacity, e.mask, e.adjustments) = (e.opacity.limited(0...1), e.mask.checked, e.adjustments.checked)
            return e
        }
        s.lensBlur.intensity = lensBlur.intensity.limited(0...100)
        s.lensBlur.falloff = lensBlur.falloff.limited(0...100)
        s.lensBlur.highlightBoost = lensBlur.highlightBoost.limited(0...100)
        s.lensBlur.focusPoint = lensBlur.focusPoint.checked
        s.lensBlur.manualGeometry = lensBlur.manualGeometry?.checked
        for weight in [\Monochrome.redWeight, \.greenWeight, \.blueWeight] { s.monochrome[keyPath: weight] = monochrome[keyPath: weight].limited(-1...2) }
        s.monochrome.contrast = monochrome.contrast.limited(-100...100)
        s.monochrome.tintHue = monochrome.tintHue.limited(0...1)
        s.monochrome.tintIntensity = monochrome.tintIntensity.limited(0...100)
        s.vignette.intensity = vignette.intensity.limited(-100...100)
        s.vignette.radius = vignette.radius.limited(0...100)
        s.vignette.falloff = vignette.falloff.limited(0...100)
        s.vignette.centerOffset = vignette.centerOffset.checked
        return s
    }
}

private extension BinaryFloatingPoint {
    func limited(_ range: ClosedRange<Self>) -> Self { isFinite ? min(max(self, range.lowerBound), range.upperBound) : range.lowerBound }
}

private extension CGPoint {
    /// Points may lie outside the photo, but not absurdly far.
    var checked: CGPoint { CGPoint(x: x.limited(-100...100), y: y.limited(-100...100)) }
}

private extension LayerAdjustment {
    var checked: LayerAdjustment {
        var a = self
        a.exposure = exposure.limited(-5...5)
        a.sharpening = sharpening.limited(0...100)
        a.noiseReduction = noiseReduction.limited(0...100)
        for value in [\Self.contrast, \.highlights, \.shadows, \.whites, \.blacks, \.temperature, \.tint, \.saturation, \.vibrance, \.clarity, \.dehaze] {
            a[keyPath: value] = self[keyPath: value].limited(-100...100)
        }
        for wheel in [\Self.shadowGrade, \.midtoneGrade, \.highlightGrade] {
            let g = self[keyPath: wheel]
            a[keyPath: wheel] = ToneGrade(hue: g.hue.limited(0...1), saturation: g.saturation.limited(0...1), luminance: g.luminance.limited(-100...100))
        }
        return a
    }
}

private extension Mask {
    var checked: Mask {
        switch self {
        case .subject, .background, .sky, .water, .land, .plants, .buildings, .ground: self
        case .brush(let strokes):
            .brush(strokes: strokes.map {
                BrushStroke(points: $0.points.map(\.checked), size: $0.size.limited(0...100), hardness: $0.hardness.limited(0...1), opacity: $0.opacity.limited(0...1), mode: $0.mode)
            })
        case .linearGradient(let start, let end, let feather): .linearGradient(start: start.checked, end: end.checked, feather: feather.limited(0...1))
        case .radialGradient(let center, let radii, let rotation, let feather, let inverted):
            .radialGradient(center: center.checked, radii: CGSize(width: radii.width.limited(0...100), height: radii.height.limited(0...100)),
                            rotation: rotation.limited(-1e6...1e6), feather: feather.limited(0...1), inverted: inverted)
        }
    }
}
