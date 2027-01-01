import Foundation

/// What most of the window needs to know about the edits. Moving a slider changes `Editor.state` many times a second but
/// rarely changes this, so a view that reads this instead is not worked out again for every step of a drag.
struct Outline: Equatable {
    struct Edit: Equatable, Identifiable {
        var id: UUID, name: String, isEnabled: Bool
        /// Only which kind it is. Its shape or strokes are a new one's.
        var mask: Mask
        var changed: Set<AdjustSection>
    }

    var edits: [Edit] = []
    var globalChanged: Set<AdjustSection> = []
    var isEdited = false
    var isHDR = false
    var crop = Crop()

    init() {}

    init(_ state: EditDocumentState, untouched: EditDocumentState) {
        edits = state.localEdits.map { Edit(id: $0.id, name: $0.name, isEnabled: $0.isEnabled, mask: $0.mask.kind, changed: $0.adjustments.changed) }
        globalChanged = state.globalAdjustments.changed
        isEdited = state != untouched
        isHDR = state.dynamicRange == .hdr
        crop = state.crop
    }

    /// Nil is Global.
    func changed(_ id: UUID?) -> Set<AdjustSection> { id.map { id in edits.first { $0.id == id }?.changed ?? [] } ?? globalChanged }
}

private extension Mask {
    var kind: Mask {
        switch self {
        case .subject, .background, .sky, .water, .land, .plants, .buildings, .ground: self
        case .brush: .newBrush
        case .linearGradient: .newLinear
        case .radialGradient: .newRadial
        }
    }
}

private extension LayerAdjustment {
    var changed: Set<AdjustSection> { self == LayerAdjustment() ? [] : Set(AdjustSection.allCases.filter { differs(in: $0.parts) }) }
}
