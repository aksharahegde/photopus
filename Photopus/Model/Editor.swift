import AppKit
import Observation

/// One open photo: its edits, how it is being viewed, undo and saving. Each window has its own.
@MainActor @Observable
final class Editor {
    struct Notice {
        enum Choice { case acknowledge, otherPhoto(EditDocumentState), revert }
        var title: String
        var text: String
        var choice = Choice.acknowledge
    }

    /// One finished change. Plain snapshots: the state is small, and nothing can fall out of step.
    struct Step { var name: String, before, after: EditDocumentState }

    private(set) var url: URL?
    private(set) var photo: Photo?
    private(set) var state = EditDocumentState() {
        didSet {
            // A different crop, such as after undo, has a different Fit.
            if tab != .crop, state.crop != oldValue.crop { viewport = Viewport() }
            // One set of points at a time: the ones that belong to what was changed last.
            if state.vignette != oldValue.vignette { showsVignettePoint = state.vignette.enabled } else if state.lensBlur != oldValue.lensBlur { showsVignettePoint = false }
        }
    }
    private(set) var isLoading = false
    /// Edits from a newer version of the app are never changed.
    private(set) var isLocked = false
    private(set) var isExporting = false
    /// A slider or wheel is being dragged.
    private(set) var isDragging = false
    private(set) var undoSteps: [Step] = []
    private(set) var redoSteps: [Step] = []
    var notice: Notice?

    // How the photo is viewed. Never saved and never undone.
    var showsOriginal = false
    var showsHDROverlay = false
    var previewsSDR = false
    var screenShowsHDR = false
    var showsMask = false
    var viewport = Viewport()
    /// Read `selectedID` instead: this one can name an edit that undo has removed.
    var selection: UUID?
    @ObservationIgnored var brush = BrushSettings.shared
    /// The stroke being painted. It joins `state` when the mouse is released.
    var painting: (edit: UUID, stroke: BrushStroke)?
    /// The mask shows by itself while it is being changed.
    private(set) var isAdjustingMask = false

    enum Tab { case adjust, effects, crop }
    var tab = Tab.adjust {
        didSet {
            findDepth()
            tabChanged(from: oldValue)
        }
    }
    /// 1 in the Crop tab, 0 elsewhere, and in between while easing from one to the other.
    var cropProgress = 0.0
    /// Shows the fine grid instead of the thirds.
    var isTurning = false
    var showsVignettePoint = false
    @ObservationIgnored var cropAnimation: Task<Void, Never>?
    @ObservationIgnored var cropWhenOpened = Crop()
    @ObservationIgnored var cropPlaced: Crop?
    @ObservationIgnored var tabBeforeCrop = Tab.adjust
    enum Depth { case unknown, finding, missing, found }
    var depth = Depth.unknown
    /// Shows the depth map instead of the photo.
    var showsDepth = false
    var showsFocusHint = false
    /// Goes up with every click, to make the focus frame pulse.
    var focusPulse = 0
    @ObservationIgnored var hintTask: Task<Void, Never>?

    enum Subject { case finding, missing, found }
    private(set) var subject = Subject.finding

    @ObservationIgnored weak var canvas: CanvasMetalView?
    @ObservationIgnored private var sidecar: Sidecar?
    @ObservationIgnored private var untouched = EditDocumentState()
    @ObservationIgnored private var beforeChange: EditDocumentState? {
        didSet { if beforeChange == nil, isDragging { (isDragging, isAdjustingMask) = (false, false) } }
    }
    @ObservationIgnored private var lastCommit = ContinuousClock.now

    var canEdit: Bool { photo != nil && !isLoading && !isLocked }
    var isEdited: Bool { photo != nil && state != untouched }
    var canBeHDR: Bool { photo.map { $0.isHDR || $0.isRAW } ?? false }
    var isHDR: Bool { state.dynamicRange == .hdr }

    /// What the canvas draws.
    var visibleState: EditDocumentState {
        var shown = state
        if showsOriginal {
            // The crop stays, so the picture does not jump.
            shown = untouched
            (shown.dynamicRange, shown.crop) = (state.dynamicRange, state.crop)
        } else if let painting {
            shown[edit: painting.edit].mask.add(painting.stroke)
        }
        // The Crop tab shows the whole photo. The canvas turns it, and a vignette belongs to the finished frame.
        if showsWholePhoto { (shown.crop, shown.vignette) = (Crop(), Vignette()) }
        return shown
    }

    // MARK: Opening

    func load(_ url: URL, fallbackFolder: URL = Sidecar.fallbackFolder) async {
        guard url != self.url else { return }
        self.url = url
        isLoading = true
        defer { isLoading = false }
        do {
            let (photo, untouched, sidecar, found) = try await Task.detached(priority: .userInitiated) {
                let photo = try Photo(url: url)
                let print = try Sidecar.fingerprint(of: url)
                var state = EditDocumentState()
                state.dynamicRange = photo.isHDR ? .hdr : .sdr
                state.source = SourceInfo(fingerprint: print, width: Int(photo.size.width), height: Int(photo.size.height))
                let sidecar = Sidecar(photo: url, fingerprint: print, fallbackFolder: fallbackFolder)
                let found = sidecar.load()
                // Draw the preview image now, so the window does not stall when it first appears.
                if case .edits(let saved) = found { _ = photo.proxy(for: saved) } else { _ = photo.proxy(for: state) }
                return (photo, state, sidecar, found)
            }.value
            (self.photo, self.untouched, self.sidecar, state) = (photo, untouched, sidecar, untouched)

            switch found {
            case .nothing: break
            case .edits(let saved):
                state = saved
                state.crop = saved.crop.checked(in: photo.size)
            case .otherPhoto(let saved):
                notice = Notice(title: "These edits were made for a different version of this photo.",
                                text: "Applying them may give unexpected results.", choice: .otherPhoto(saved))
            case .newer:
                isLocked = true
                notice = Notice(title: "These edits were made with a newer version of Photopus.",
                                text: "Update Photopus to change them. Your edits have not been changed.")
            case .damaged:
                sidecar.backUp()
                notice = Notice(title: "The saved edits for this photo can’t be read.",
                                text: "The file may be damaged. A copy has been kept, and you can start again from the original photo.")
            }
            NSDocumentController.shared.noteNewRecentDocumentURL(url)
            Task { subject = await photo.subject.find(in: photo) ? .found : .missing }
            findDepth()
        } catch {
            self.url = nil
            notice = Notice(title: "“\(url.lastPathComponent)” can’t be opened.",
                            text: error as? PhotoError == .unsupported ? "Photopus doesn’t support this file type." : "The file may be damaged or missing.")
        }
    }

    func startFresh() {
        sidecar?.backUp()
    }

    func applyAnyway(_ saved: EditDocumentState) {
        state = saved
        state.source = untouched.source
        state.crop = saved.crop.checked(in: photo?.size ?? .zero)
        save()
        findDepth()
    }

    // MARK: Changing

    /// Live changes during a drag. Follow with `commit` when it ends.
    func update(_ body: (inout EditDocumentState) -> Void) {
        guard canEdit else { return }
        if beforeChange == nil { beforeChange = state; isDragging = true }
        // On a copy, so `body` may also read the editor.
        var new = state
        body(&new)
        state = new
    }

    func showMaskWhileDragging() { if canEdit { isAdjustingMask = true } }

    /// Ends a drag as one undo step.
    func commit(_ name: String) {
        guard let before = beforeChange else { return }
        beforeChange = nil
        guard before != state else { return }
        undoSteps.append(Step(name: name, before: before, after: state))
        redoSteps = []
        lastCommit = .now
        save()
    }

    func change(_ name: String, _ body: (inout EditDocumentState) -> Void) {
        commit(name)
        update(body)
        commit(name)
    }

    /// The first click of a double-click already moved the slider and recorded a step.
    /// Changing where that step ends, rather than adding another, keeps the reset to one undo.
    func resetAfterDoubleClick(_ name: String, _ body: (inout EditDocumentState) -> Void) {
        if let before = beforeChange { state = before; beforeChange = nil }
        guard canEdit, let last = undoSteps.last, last.name == name, .now - lastCommit < .seconds(NSEvent.doubleClickInterval) else {
            change(name, body)
            return
        }
        var new = state // see `update`
        body(&new)
        state = new
        undoSteps[undoSteps.count - 1].after = state
        if last.before == state { undoSteps.removeLast() }
        save()
    }

    /// Removes the step the first click of a double-click just made.
    func takeBack(_ name: String) {
        guard let last = undoSteps.last, last.name == name, .now - lastCommit < .seconds(NSEvent.doubleClickInterval) else { return }
        state = last.before
        undoSteps.removeLast()
        save()
    }

    func revert() { change("Revert to Original") { $0 = untouched } }

    func undo() {
        guard painting == nil else { return } // the stroke is not a step yet
        beforeChange.map { state = $0 } // a drag still in progress is dropped
        beforeChange = nil
        guard canEdit, let step = undoSteps.popLast() else { return }
        state = step.before
        redoSteps.append(step)
        save()
    }

    func redo() {
        guard canEdit, beforeChange == nil, painting == nil, let step = redoSteps.popLast() else { return }
        state = step.after
        undoSteps.append(step)
        save()
    }

    private func save() {
        sidecar?.save(state) { [weak self] in
            Task { @MainActor in
                guard let self, let url = self.url else { return }
                self.notice = Notice(title: "Unable to save changes.",
                                     text: "Photopus can’t write to the folder “\(url.deletingLastPathComponent().lastPathComponent)”.")
            }
        }
    }

    // MARK: Export (basic; Phase 8 adds the full sheet)

    func export(to target: URL) async {
        guard let photo, let url, !isExporting else { return }
        isExporting = true
        defer {
            isExporting = false
            canvas?.needsDisplay = true // drawing frees the full-size images the export needed
        }
        let state = state
        do {
            try await Task.detached(priority: .userInitiated) {
                // Without this, exporting right after opening would miss the subject.
                if state.localEdits.contains(where: \.mask.needsSubject) { _ = await photo.subject.find(in: photo) }
                if state.lensBlur.isActive, state.lensBlur.mode == .auto {
                    _ = await photo.depth.find(in: photo)
                    _ = await photo.subject.find(in: photo)
                }
                try Renderer.shared.exportJPEG(photo, state, to: target, original: url)
            }.value
        } catch {
            notice = Notice(title: "Unable to export the photo.", text: error is ExportError
                            ? "The original photo can’t be replaced. Choose a different name." : error.localizedDescription)
        }
    }
}
