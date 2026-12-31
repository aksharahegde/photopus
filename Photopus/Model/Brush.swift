import CoreGraphics
import Foundation
import Observation

/// How the brush is set. Belongs to the app, not to a photo: remembered between launches and never undone.
@MainActor @Observable
final class BrushSettings {
    static let shared = BrushSettings()
    static let sizes = 2.0...400.0

    /// Width in screen points, so zooming in paints finer.
    var size: Double { didSet { defaults.set(size, forKey: "brush.size") } }
    /// These two are 0...100, for sliders.
    var hardness: Double { didSet { defaults.set(hardness, forKey: "brush.hardness") } }
    var opacity: Double { didSet { defaults.set(opacity, forKey: "brush.opacity") } }
    var erases = false
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        func saved(_ key: String, _ standard: Double, _ range: ClosedRange<Double>) -> Double {
            min(max(defaults.object(forKey: key) as? Double ?? standard, range.lowerBound), range.upperBound)
        }
        self.defaults = defaults
        size = saved("brush.size", 60, Self.sizes)
        hardness = saved("brush.hardness", 50, 0...100)
        opacity = saved("brush.opacity", 100, 0...100)
    }

    /// The `[` and `]` keys. Steps grow with the brush.
    func resize(up: Bool) {
        let step = max((size * 0.15).rounded(), 1)
        size = min(max((size + (up ? step : -step)).rounded(), Self.sizes.lowerBound), Self.sizes.upperBound)
    }
}

extension Mask {
    static let newBrush = Mask.brush(strokes: [])

    var isBrush: Bool { if case .brush = self { true } else { false } }

    mutating func add(_ stroke: BrushStroke) {
        if case .brush(let strokes) = self { self = .brush(strokes: strokes + [stroke]) }
    }
}

extension Editor {
    var isBrushSelected: Bool { tab == .adjust && selectedEdit?.mask.isBrush ?? false }
    /// Not while the original is shown or the edit is off, because the result would be invisible.
    var canPaint: Bool { canEdit && !showsOriginal && isBrushSelected && selectedEdit.map { $0.mask.isBrush && $0.isEnabled } ?? false }

    /// `p` is in the canvas, in points with y down, like everything that uses `CanvasMap`.
    func beginStroke(at p: CGPoint, erases: Bool, _ map: CanvasMap) {
        endStroke()
        guard canPaint, let id = selectedID else { return }
        painting = (id, BrushStroke(points: [Self.rounded(map.source(p))], size: brush.size / map.longEdge, hardness: brush.hardness / 100,
                                    opacity: brush.opacity / 100, mode: erases || brush.erases ? .erase : .paint))
    }

    func extendStroke(to p: CGPoint, _ map: CanvasMap) {
        guard let stroke = painting?.stroke, let last = stroke.points.last.map(map.view) else { return }
        // Closer points would only make the file larger.
        guard hypot(p.x - last.x, p.y - last.y) >= max(1, stroke.size * map.longEdge * 0.02) else { return }
        painting?.stroke.points.append(Self.rounded(map.source(p)))
    }

    /// The stroke becomes part of the edit, as one undo step.
    func endStroke() {
        guard let (id, stroke) = painting else { return }
        painting = nil
        change("Brush Stroke") { $0[edit: id].mask.add(stroke) }
    }

    /// Five digits are under a tenth of a pixel at 50 MP, and a third of the file size.
    private static func rounded(_ p: CGPoint) -> CGPoint {
        CGPoint(x: (p.x * 1e5).rounded() / 1e5, y: (p.y * 1e5).rounded() / 1e5)
    }
}
