import SwiftUI

/// Image ▸ Describe an Edit. See docs/phases/phase-31.md.
extension Editor {
    /// Not in Crop, as Auto, so a crop in progress is never left half done.
    var canDescribe: Bool { canEdit && !isDescribing && tab != .crop }

    /// ⌘K: opens the field, or gives it back its focus if it is open.
    func openDescribe() {
        guard canDescribe else { return }
        note = nil
        showsDescribe = true
        describeFocus += 1
    }

    func describe(_ request: String) {
        let request = request.trimmingCharacters(in: .whitespacesAndNewlines)
        guard canDescribe, !request.isEmpty, let photo else { return }
        isDescribing = true
        // Weak, so a window closed while the model works doesn't get the edit saved after all.
        Task { [weak self] in
            defer { self?.isDescribing = false }
            let moves: [DescribedEdit.Move]
            do { moves = try await DescribedEdit.ask(request) } catch {
                if self?.photo === photo { self?.showNote("Apple Intelligence couldn't do that.") }
                return
            }
            guard self?.photo === photo else { return }
            // Which parts the photo has is only known once they have been looked for, and only the named ones are.
            let named = moves.compactMap(\.part.mask)
            let hasSubject = named.contains(where: \.needsSubject) ? await photo.subject.find(in: photo) : false
            let hasAreas = named.contains(where: \.needsAreas) ? await photo.areas.find(in: photo) : false
            let hasParts = named.contains(where: \.needsParts) ? await photo.areas.findParts(in: photo) : false
            while self?.isBusy(with: photo) == true { try? await Task.sleep(for: .milliseconds(50)) }
            guard let self, self.photo === photo else { return }
            applyDescribed(moves) { mask in
                mask.needsSubject ? hasSubject : (mask.needsParts ? hasParts : hasAreas) && photo.areas.share(mask) > 0
            }
        }
    }

    /// On the edits as they are now, as one step.
    func applyDescribed(_ moves: [DescribedEdit.Move], has: (Mask) -> Bool) {
        guard canEdit else { return }
        // The Crop tab may have opened while the model worked. Leaving it now would finish a crop in progress.
        guard tab != .crop else { return showNote("Leave Crop to describe an edit.") }
        let result = DescribedEdit.apply(moves, to: state, has: has)
        guard result.state != state else { return showNote(result.note.isEmpty ? Self.nothingToDo : result.note) }
        tab = .adjust
        change(Self.describeName) { $0 = result.state }
        selection = result.selection
        showNote(result.note)
    }

    static let describeName = "Describe Edit"

    /// A short line over the photo that fades, like "Nothing to change".
    func showNote(_ text: String, for seconds: Double = 4) {
        noteTask?.cancel()
        note = text
        AccessibilityNotification.Announcement(text).post()
        noteTask = Task {
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled { note = nil }
        }
    }
}
