import SwiftUI

extension Editor {
    /// Not in Crop, where the vignette is hidden and the whole result would not be visible.
    var canAuto: Bool { canEdit && !isFindingAuto && tab != .crop }

    /// Looks at the photo, then makes the edits it needs as one step.
    func auto() {
        guard canAuto, let photo else { return }
        isFindingAuto = true
        Task {
            let facts = await Task.detached(priority: .userInitiated) { await AutoFacts.look(at: photo) }.value
            // A drag or stroke that is still going on would end up in the same step.
            while self.photo === photo, isDragging || painting != nil { try? await Task.sleep(for: .milliseconds(50)) }
            isFindingAuto = false
            if self.photo === photo { applyAuto(facts) }
        }
    }

    /// On the edits as they are now, not as they were when Auto started.
    func applyAuto(_ facts: AutoFacts) {
        guard canEdit else { return }
        let new = AutoEdit.plan(facts, for: state)
        guard new != state else { return showNothingToDo() }
        change("Auto") { $0 = new }
        // So the whole result shows, without a mask or handles over it.
        (selection, showsOriginal) = (nil, false)
        findDepth()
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
