import Foundation

/// What the badge says after Undo and Redo, and history that lasts until you quit. See docs/phases/phase-44.md.
extension Editor {
    /// A photo's steps, and the edits they belong to.
    struct History {
        var state: EditDocumentState, undo, redo: [Step]
    }

    static func undid(_ step: Step) -> String { told("Undid", step, step.after, step.before) }
    static func redid(_ step: Step) -> String { told("Redid", step, step.before, step.after) }

    /// "Undid Exposure · Subject, +0.85 → +0.40". The place and numbers only when the step changed just one of them.
    private static func told(_ verb: String, _ step: Step, _ from: EditDocumentState, _ to: EditDocumentState) -> String {
        var text = "\(verb) \(step.name)"
        let (place, slider) = (step.place, step.slider)
        if let place, !step.name.contains(place) { text += " · \(place)" }
        if let slider { text += ", \(slider.text(from)) → \(slider.text(to))" }
        return text
    }
}

extension Editor.Step {
    /// The local edit or effect it changed. Nil for the whole photo, or more than one.
    var place: String? {
        if let id = editID { return (after.localEdits + before.localEdits).first { $0.id == id }?.name }
        func isAll<T>(_ part: WritableKeyPath<EditDocumentState, T>) -> Bool {
            var state = before
            state[keyPath: part] = after[keyPath: part]
            return before != after && state == after
        }
        return isAll(\.lensBlur) ? "Lens Blur" : isAll(\.monochrome) ? "Black & White" : isAll(\.vignette) ? "Vignette" : nil
    }

    /// The one local edit it changed, added or deleted, if it changed nothing else.
    private var editID: UUID? {
        var state = before
        state.localEdits = after.localEdits
        guard state == after else { return nil }
        let old = Dictionary(uniqueKeysWithValues: before.localEdits.map { ($0.id, $0) })
        let new = Dictionary(uniqueKeysWithValues: after.localEdits.map { ($0.id, $0) })
        let changed = Set(old.keys).union(new.keys).filter { old[$0] != new[$0] }
        return changed.count == 1 ? changed.first : nil
    }

    /// The one slider it moved, if it changed nothing else.
    fileprivate var slider: Slider? {
        // Turning the photo also fits the crop.
        if name == "Straighten" { return Slider(path: \.crop.rotationDegrees, decimals: 1, symbol: "°") }
        let id = editID
        var all = LayerAdjustment.sliders.map { slider in
            let layer: WritableKeyPath<EditDocumentState, LayerAdjustment> = \.[adjustments: id]
            return Slider(path: layer.appending(path: slider), decimals: slider == \.exposure ? 2 : 0,
                          isSigned: slider != \.sharpening && slider != \.noiseReduction)
        }
        if let id {
            all += [Slider(path: \.[edit: id].opacityPercent, isSigned: false), Slider(path: \.[edit: id].featherPercent, isSigned: false)]
        } else {
            all += Slider.effects
        }
        return all.first { slider in
            guard before[keyPath: slider.path] != after[keyPath: slider.path] else { return false }
            // Both are set, because a percentage may not come back as exactly the same fraction.
            var (old, new) = (before, after)
            old[keyPath: slider.path] = after[keyPath: slider.path]
            new[keyPath: slider.path] = after[keyPath: slider.path]
            return old == new
        }
    }
}

/// How a slider's number is written, the same as in the inspector.
private struct Slider {
    let path: WritableKeyPath<EditDocumentState, Double>
    var decimals = 0
    var isSigned = true
    var symbol = ""

    @MainActor func text(_ state: EditDocumentState) -> String { NumberField.format(state[keyPath: path], decimals, signed: isSigned) + symbol }

    static var effects: [Slider] {
        [Slider(path: \.lensBlur.intensity, isSigned: false), Slider(path: \.lensBlur.falloff, isSigned: false), Slider(path: \.lensBlur.highlightBoost, isSigned: false),
         Slider(path: \.monochrome.redPercent), Slider(path: \.monochrome.greenPercent), Slider(path: \.monochrome.bluePercent), Slider(path: \.monochrome.contrast),
         Slider(path: \.monochrome.tintIntensity, isSigned: false), Slider(path: \.monochrome.hueDegrees, isSigned: false, symbol: "°"),
         Slider(path: \.vignette.intensity), Slider(path: \.vignette.radius, isSigned: false), Slider(path: \.vignette.falloff, isSigned: false)]
    }
}
