import Foundation

/// Everything that describes an edit. A plain value, so undo, saving and tests stay simple.
struct EditDocumentState: Codable, Equatable, Sendable {
    static let currentSchemaVersion = 1

    var schemaVersion = currentSchemaVersion
    var source: SourceInfo?
    var dynamicRange = DynamicRange.sdr
    var globalAdjustments = LayerAdjustment()
    var localEdits: [LocalEdit] = []
    var lensBlur = LensBlur()
    var monochrome = Monochrome()
    var vignette = Vignette()
    var crop = Crop()
}

enum DynamicRange: String, Codable, Sendable { case sdr, hdr }

struct SourceInfo: Codable, Equatable, Sendable {
    var fingerprint: String
    var width: Int
    var height: Int
    var colorSpace: String?
    var hasEmbeddedDepth = false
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
    var mask: Mask
    var adjustments = LayerAdjustment()
}

/// All geometry is relative to the uncropped photo: points from its bottom left as fractions of width and height,
/// radii as fractions of the long edge, rotation in degrees anticlockwise, feather 0...1.
enum Mask: Codable, Equatable, Sendable {
    case subject
    case background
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
