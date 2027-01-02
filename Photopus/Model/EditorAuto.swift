import SwiftUI

extension Editor {
    /// Not in Crop, where the vignette is hidden and the whole result would not be visible.
    var canAuto: Bool { canEdit && !isFindingAuto && tab != .crop }

    /// Looks at the photo, then makes the edits it needs as one step.
    func auto() {
        guard canAuto, let photo else { return }
        isFindingAuto = true
        let crop = state.crop
        // Weak, so a window closed meanwhile doesn't get the edit saved after all.
        Task { [weak self] in
            let facts = await Task.detached(priority: .userInitiated) { await AutoFacts.look(at: photo, crop: crop) }.value
            // A drag or stroke that is still going on would end up in the same step.
            while self?.isBusy(with: photo) == true { try? await Task.sleep(for: .milliseconds(50)) }
            guard let self else { return }
            isFindingAuto = false
            if self.photo === photo { applyAuto(facts) }
        }
    }

    /// A drag or stroke is still going on. Ask through a weak reference: a window closed halfway through a drag never ends it.
    func isBusy(with photo: Photo) -> Bool { canEdit && self.photo === photo && (isDragging || painting != nil) }

    /// On the edits as they are now, not as they were when Auto started.
    func applyAuto(_ facts: AutoFacts) {
        guard canEdit, let photo else { return }
        var new = AutoEdit.plan(facts, for: state)
        // Your taste, from photos like this one, on the sliders nobody had set.
        let before = state.globalAdjustments, estimate = taste.estimate(for: facts, photo: state.source?.fingerprint ?? "")
        for (slider, _) in Taste.sliders where Taste.isFree(slider, before: before) {
            new.globalAdjustments[keyPath: slider] += estimate.nudge[keyPath: slider]
        }
        // Sliders Auto only ever raises from 0: taste for less must not take them below, which would also mark the file a newer schema.
        new.globalAdjustments.noiseReduction = max(new.globalAdjustments.noiseReduction, 0)
        new.globalAdjustments.dehaze = max(new.globalAdjustments.dehaze, 0)
        // Auto's own local edits are always free: Auto rewrote them just now. Only the first of a kind, the one it rewrote.
        var nudged = Set<String>()
        for i in new.localEdits.indices {
            guard let key = Taste.key(new.localEdits[i]), let nudge = estimate.localNudge[key], nudged.insert(key).inserted else { continue }
            // Not Noise Reduction or Dehaze: Auto never puts them on a local edit, and each one would work on the whole photo again.
            for (slider, _) in Taste.sliders where slider != \LayerAdjustment.noiseReduction && slider != \LayerAdjustment.dehaze { new.localEdits[i].adjustments[keyPath: slider] += nudge[keyPath: slider] }
        }
        // Only a photo nobody has cropped or turned is straightened. A crop of yours stays as it is. Not while the Crop tab
        // is open either, where Cancel would take back the turn and leave the rest.
        if let level = facts.level, new.crop == Crop(), tab != .crop { new.crop = AutoFrame.whole(photo.size, turnedBy: level) }
        guard new != state else { return showNothingToDo() }
        // Measured against what Auto does by itself on a fresh photo, so taste doesn't count twice.
        let fresh = AutoEdit.plan(facts, for: EditDocumentState())
        let base = Taste.Base(facts: facts, auto: fresh.globalAdjustments, before: before, nudge: estimate, generation: taste.generation, autoEdits: Taste.autoEdits(fresh))
        change(Self.autoName, learningFrom: base) { $0 = new }
        // So the whole result shows, without a mask or handles over it.
        (selection, showsOriginal) = (nil, false)
        findDepth()
    }

    // MARK: In the Crop tab

    var canAutoCrop: Bool { canEdit && !isFindingAuto && tab == .crop && !isDragging }

    /// Straightens and crops by the rules photographers frame by. Your crop stays when nothing is clearly better.
    func autoCrop() {
        guard canAutoCrop, let photo else { return }
        isFindingAuto = true
        let now = state.crop
        Task { [weak self] in
            let crop = await Task.detached(priority: .userInitiated) { await AutoFrame.propose(for: photo, instead: now) }.value
            while self?.isBusy(with: photo) == true { try? await Task.sleep(for: .milliseconds(50)) }
            guard let self else { return }
            isFindingAuto = false
            if self.photo === photo { applyAutoCrop(crop) }
        }
    }

    /// Only while the Crop tab is still open: leaving it, or Cancel, means you no longer want the result.
    func applyAutoCrop(_ crop: Crop) {
        guard canEdit, tab == .crop, let photo else { return }
        let crop = crop.checked(in: photo.size)
        guard !crop.isSame(as: state.crop) else { return showNothingToDo() }
        change("Auto Crop") { $0.crop = crop }
    }

    private func showNothingToDo() {
        hintTask?.cancel()
        (showsFocusHint, showsNothingToDo) = (false, true)
        AccessibilityNotification.Announcement(Self.nothingToDo).post()
        hintTask = Task {
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { showsNothingToDo = false }
        }
    }

    static let nothingToDo = "Nothing to change"
}
