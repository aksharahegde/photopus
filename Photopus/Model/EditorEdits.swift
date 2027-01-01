import AppKit

/// Reading and changing one local edit through a key path, so sliders do not care which edit is selected.
extension EditDocumentState {
    /// Nil is Global.
    subscript(adjustments id: UUID?) -> LayerAdjustment {
        get { id.map { self[edit: $0].adjustments } ?? globalAdjustments }
        set { if let id { self[edit: id].adjustments = newValue } else { globalAdjustments = newValue } }
    }

    /// An edit that no longer exists reads as an empty one and ignores changes. SwiftUI may ask for a
    /// moment after a delete.
    subscript(edit id: UUID) -> LocalEdit {
        get { localEdits.first { $0.id == id } ?? LocalEdit(id: id, name: "", mask: .subject) }
        set { if let i = localEdits.firstIndex(where: { $0.id == id }) { localEdits[i] = newValue } }
    }
}

extension LocalEdit {
    /// For sliders, which work in 0...100.
    var opacityPercent: Double {
        get { opacity * 100 }
        set { opacity = newValue / 100 }
    }

    var featherPercent: Double {
        get {
            switch mask {
            case .linearGradient(_, _, let feather), .radialGradient(_, _, _, let feather, _): feather * 100
            default: 0
            }
        }
        set {
            switch mask {
            case .linearGradient(let start, let end, _): mask = .linearGradient(start: start, end: end, feather: newValue / 100)
            case .radialGradient(let center, let radii, let rotation, _, let inverted):
                mask = .radialGradient(center: center, radii: radii, rotation: rotation, feather: newValue / 100, inverted: inverted)
            default: break
            }
        }
    }

    var isInverted: Bool {
        get { if case .radialGradient(_, _, _, _, true) = mask { true } else { false } }
        set {
            if case .radialGradient(let center, let radii, let rotation, let feather, _) = mask {
                mask = .radialGradient(center: center, radii: radii, rotation: rotation, feather: feather, inverted: newValue)
            }
        }
    }
}

extension Mask {
    var title: String {
        switch self {
        case .subject: "Subject"
        case .background: "Background"
        case .sky: "Sky"
        case .water: "Water"
        case .land: "Land"
        case .plants: "Plants"
        case .buildings: "Buildings"
        case .ground: "Ground"
        case .brush: "Brush"
        case .linearGradient: "Linear Gradient"
        case .radialGradient: "Radial Gradient"
        }
    }

    var symbol: String {
        switch self {
        case .subject: "person.fill"
        case .background: "person.and.background.dotted"
        case .sky: "cloud.sun.fill"
        case .water: "water.waves"
        case .land: "mountain.2.fill"
        case .plants: "leaf.fill"
        case .buildings: "building.2.fill"
        case .ground: "road.lanes"
        case .brush: "paintbrush.pointed.fill"
        case .linearGradient: "square.tophalf.filled"
        case .radialGradient: "circle.circle"
        }
    }

    var needsSubject: Bool { self == .subject || self == .background }
    var needsAreas: Bool { [.sky, .water, .land, .plants, .buildings, .ground].contains(self) }
    var needsParts: Bool { [.plants, .buildings, .ground].contains(self) }
    /// For "Finding the subject" and "No sky found".
    var wanted: String { needsSubject ? "subject" : title.lowercased() }

    /// The top half, as for a sky.
    static let newLinear = Mask.linearGradient(start: CGPoint(x: 0.5, y: 0.8), end: CGPoint(x: 0.5, y: 0.45), feather: 1)
    static let newRadial = Mask.radialGradient(center: CGPoint(x: 0.5, y: 0.5), radii: CGSize(width: 0.2, height: 0.2), rotation: 0, feather: 0.5, inverted: false)
}

extension Editor {
    /// Nil means Global. Undo can remove the selected edit, and Global takes over until it returns.
    var selectedID: UUID? {
        get { selection.flatMap { id in outline.edits.contains { $0.id == id } ? id : nil } }
        set { selection = newValue }
    }

    /// For commands that act on the selected edit: none on the Effects tab, where the selection cannot be seen.
    var shownID: UUID? { tab == .adjust ? selectedID : nil }

    var selectedEdit: LocalEdit? { selectedID.map { state[edit: $0] } }

    /// Its kind of mask, without its shape or strokes.
    var selectedMask: Mask? { selection.flatMap { id in outline.edits.first { $0.id == id }?.mask } }

    /// Whether a mask can be drawn. Brushes and gradients always can.
    func search(for mask: Mask) -> Search {
        if mask.needsSubject { return subject }
        guard mask.needsAreas else { return .found }
        if areas == .found && photo?.areas.share(mask) == 0 { return .missing }
        return mask.needsParts && areas == .found ? parts : areas
    }

    /// Only when an edit needs them, because most photos never do. The same for plants, buildings and ground.
    func findAreas() {
        guard let photo else { return }
        if !isLookingForAreas, outline.edits.contains(where: \.mask.needsAreas) {
            isLookingForAreas = true
            Task {
                let isFound = await photo.areas.find(in: photo)
                if self.photo === photo { areas = isFound ? .found : .missing }
            }
        }
        if !isLookingForParts, outline.edits.contains(where: \.mask.needsParts) {
            isLookingForParts = true
            Task {
                let isFound = await photo.areas.findParts(in: photo)
                if self.photo === photo { parts = isFound ? .found : .missing }
            }
        }
    }

    func addEdit(_ mask: Mask) {
        // Pressing B twice must not leave an empty edit behind.
        guard canEdit, mask != .newBrush || selectedEdit?.mask != mask else { return }
        tab = .adjust
        let edit = LocalEdit(name: state.freeName(mask.title), mask: mask)
        change("Add \(mask.title)") { $0.localEdits.append(edit) }
        selection = edit.id
        if mask.isBrush { canvas?.window?.makeFirstResponder(canvas) }
    }


    func duplicateEdit(_ id: UUID) {
        guard canEdit, let i = state.localEdits.firstIndex(where: { $0.id == id }) else { return }
        var copy = state.localEdits[i]
        copy.id = UUID()
        copy.name = state.freeName(copy.name)
        copy.isAuto = nil // now it is the user's
        change("Duplicate Edit") { $0.localEdits.insert(copy, at: i + 1) }
        selection = copy.id
    }

    func deleteEdit(_ id: UUID) {
        change("Delete Edit") { $0.localEdits.removeAll { $0.id == id } }
    }

    func renameEdit(_ id: UUID, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { change("Rename Edit") { $0[edit: id].name = name } }
    }

    func toggleEdit(_ id: UUID) {
        change(state[edit: id].isEnabled ? "Turn Off Edit" : "Turn On Edit") { $0[edit: id].isEnabled.toggle() }
    }

    func resetEdit(_ id: UUID?) {
        change("Reset \(id.map { state[edit: $0].name } ?? "Global")") { $0[adjustments: id] = LayerAdjustment() }
    }

    /// Puts an edit where `target` is now.
    func moveEdit(_ id: UUID, to target: Int) {
        guard let from = state.localEdits.firstIndex(where: { $0.id == id }), state.localEdits.indices.contains(target) else { return }
        change("Move Edit") { $0.localEdits.insert($0.localEdits.remove(at: from), at: target) }
    }

    func moveEdit(_ id: UUID, by offset: Int) {
        if let from = state.localEdits.firstIndex(where: { $0.id == id }) { moveEdit(id, to: from + offset) }
    }
}

extension EditDocumentState {
    /// "Subject", then "Subject 2". A copy of "Subject 2" becomes "Subject 3".
    func freeName(_ wanted: String) -> String {
        let base = wanted.replacing(/\ \d+$/, with: "")
        let taken = Set(localEdits.map(\.name))
        return taken.contains(base) ? (2...).lazy.map { "\(base) \($0)" }.first { !taken.contains($0) }! : base
    }
}
