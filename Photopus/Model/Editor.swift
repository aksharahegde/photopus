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
    struct Step {
        var name: String, before, after: EditDocumentState
        /// Set on an Auto step: what Auto learns from while the step can be undone.
        var learningFrom: Taste.Base?
        /// Set on an Auto Amount or Preset Amount step: how much of the Auto or preset before it applies.
        var amount: Double?
        /// Set on a preset's steps (choosing, Amount and removing it): which preset. Taste leaves out what they changed.
        var preset: String?
        /// Set when it took another change out, if that matters to Taste.
        var removed: Removed?
        enum Removed { case auto, preset }
    }

    private(set) var url: URL?
    private(set) var photo: Photo?
    private(set) var state = EditDocumentState() {
        didSet {
            let new = Outline(state, untouched: untouched)
            if new != outline { outline = new; findAreas() }
            findDepth() // free unless depth is still unknown
            if state != oldValue {
                measureHistogram()
                // A preview shows a look from the old edits; the pointer has to move again to see one.
                (previewedPreset, previewedStep) = (nil, nil)
            }
            // A different crop, such as after undo, has a different Fit.
            if tab != .crop, state.crop != oldValue.crop { viewport = Viewport() }
            // One set of points at a time: the ones that belong to what was changed last.
            if state.vignette != oldValue.vignette { showsVignettePoint = state.vignette.enabled } else if state.lensBlur != oldValue.lensBlur { showsVignettePoint = false }
        }
    }
    /// Always in step with `state`. Views should read this where they can: see `Outline`.
    private(set) var outline = Outline()
    private(set) var isLoading = false
    /// Edits from a newer version of the app are never changed.
    private(set) var isLocked = false
    /// Its window shows another photo now. What Auto still finds for this one must not be saved.
    @ObservationIgnored private var isClosed = false
    private(set) var isExporting = false
    var showsExport = false {
        didSet { if showsExport != oldValue { if showsExport { prepareExport() } else { releasePrepared() } } }
    }
    @ObservationIgnored private var preparing: Task<Void, Never>?
    private(set) var hasLocation = false
    @ObservationIgnored private var exportTask: Task<Void, any Error>?
    /// A slider or wheel is being dragged.
    private(set) var isDragging = false
    private(set) var undoSteps: [Step] = []
    /// Auto Amount or Preset Amount while it is dragged. Only one of them shows at a time.
    var draggingAmount: Double?
    private(set) var redoSteps: [Step] = []
    var notice: Notice?

    // How the photo is viewed. Never saved and never undone.
    var showsOriginal = false
    /// Before & After: where the divider is, as a fraction of the canvas width. Nil is off. See docs/phases/phase-40.md.
    var split: Double?
    var showsHDROverlay = false
    var previewsSDR = false
    var screenShowsHDR = false
    var showsMask = false
    /// Phase 43: red where pure white, blue where pure black. `isShowingClipping` is while Whites or Blacks is dragged.
    var showsClipping = false
    private(set) var isShowingClipping = false
    /// Measured while the histogram is on screen. See docs/phases/phase-43.md.
    private(set) var histogram: Histogram?
    var wantsHistogram = false { didSet { if wantsHistogram, !oldValue { measureHistogram() } } }
    @ObservationIgnored private var histogramTask: Task<Void, Never>?
    @ObservationIgnored private var histogramIsStale = false
    /// The preset tile under the pointer, "" for Original. The canvas shows it until the pointer leaves. See docs/phases/phase-39.md.
    var previewedPreset: String?
    /// History: where its list shows, and the step pointed at, as in `state(afterStep:)`. See docs/phases/phase-44.md.
    var historyPlace: HistoryPlace?
    var previewedStep: Int? { didSet { if previewedStep == nil { previewedRemoval = nil } } }
    /// Its remove button is pointed at: the photo shows without that change.
    var previewedRemoval: HistoryRow?
    /// Previous or Next Photo: the window opens this one next. See docs/phases/phase-42.md.
    var wantsURL: URL?
    /// Save as Preset… asks for a name.
    var showsSavePreset = false
    var viewport = Viewport()
    /// The canvas in pixels, and its pixels per point. Set by the canvas, for the zoom indicator.
    var canvasSize = CGSize.zero
    var canvasBacking: CGFloat = 2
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
            (previewedPreset, previewedStep) = (nil, nil)
            if tab == .crop { split = nil }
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
    /// Auto is looking at the photo.
    var isFindingAuto = false
    var showsNothingToDo = false
    /// Describe an Edit: whether its field shows, whether the model is working, and what it did.
    var showsDescribe = false
    /// Counts ⌘K presses, so the field takes its focus back when it is already open.
    var describeFocus = 0
    var isDescribing = false
    var note: String?
    /// The file the latest export wrote, while its Show in Finder capsule shows. See docs/phases/phase-36.md.
    var exported: URL?
    @ObservationIgnored var exportedTask: Task<Void, Never>?
    @ObservationIgnored var noteTask: Task<Void, Never>?

    enum Search { case finding, missing, found }
    private(set) var subject = Search.finding
    var areas = Search.finding
    var parts = Search.finding
    @ObservationIgnored var isLookingForAreas = false
    @ObservationIgnored var isLookingForParts = false

    @ObservationIgnored weak var canvas: CanvasMetalView?
    @ObservationIgnored private var sidecar: Sidecar?
    /// Finds the photo after it is moved or renamed.
    @ObservationIgnored private var bookmark: Data?
    /// Off in tests, which must not fill the real folder.
    @ObservationIgnored private var keepsPicture = false
    @ObservationIgnored private var pictureTask: Task<Void, Never>?
    @ObservationIgnored private var untouched = EditDocumentState()
    @ObservationIgnored private(set) var beforeChange: EditDocumentState? {
        didSet {
            if beforeChange == nil, isDragging { (isDragging, isAdjustingMask, isShowingClipping) = (false, false, false) }
            if beforeChange == nil { draggingAmount = nil }
        }
    }
    /// History of every photo edited since launch, by its edits file, so Previous and Next Photo or a closed window don't lose it.
    /// ponytail: kept until quitting; snapshots share their strokes, so drop the oldest photos only if memory ever shows it.
    private static var histories: [URL: History] = [:]
    @ObservationIgnored private var lastCommit = ContinuousClock.now
    /// What Auto learns from. The real one for photos whose edits are saved in the real folder, so tests never touch it.
    @ObservationIgnored var taste = Taste.Memory(file: nil)

    var canEdit: Bool { photo != nil && !isLoading && !isLocked && !isClosed }
    var isEdited: Bool { photo != nil && outline.isEdited }
    var canBeHDR: Bool { photo.map { $0.isHDR || $0.isRAW } ?? false }
    var isHDR: Bool { outline.isHDR }

    /// What the canvas draws.
    var visibleState: EditDocumentState {
        var shown = state
        if showsOriginal {
            shown = originalState
        } else if let painting {
            shown[edit: painting.edit].mask.add(painting.stroke)
        } else if let previewedStep, beforeChange == nil, let then = previewedRemoval.flatMap(stateWithout) ?? self.state(afterStep: previewedStep) {
            shown = then
            // The position of a zoomed photo belongs to the crop it has now.
            if viewport.zoom != nil { shown.crop = state.crop }
        } else if let id = previewedPreset, beforeChange == nil {
            let base = presetBase
            shown = Preset.named(id)?.apply(to: base) ?? base
            shown.crop = state.crop
        }
        // The Crop tab shows the whole photo. The canvas turns it, and a vignette belongs to the finished frame.
        if showsWholePhoto { (shown.crop, shown.vignette) = (Crop(), Vignette()) }
        return shown
    }

    /// The canvas shows the depth map instead of the photo.
    var showsDepthMap: Bool {
        showsDepth && tab == .effects && state.lensBlur.enabled && state.lensBlur.mode == .auto && !showsOriginal
    }

    /// Before & After is drawn: not over the original, the depth map or the Crop tab's whole photo.
    var drawnSplit: Double? { showsOriginal || showsDepthMap || showsWholePhoto || previewedStep != nil ? nil : split }

    /// The photo without edits. The crop stays, so the picture does not jump.
    var originalState: EditDocumentState {
        var shown = untouched
        (shown.dynamicRange, shown.crop) = (state.dynamicRange, state.crop)
        return shown
    }

    // MARK: Opening

    func load(_ url: URL, editsFolder: URL = Sidecar.folder) async {
        guard url != self.url else { return }
        self.url = url
        isLoading = true
        defer { isLoading = false }
        do {
            let (photo, untouched, sidecar, found, hasLocation) = try await Task.detached(priority: .userInitiated) {
                let photo = try Photo(url: url)
                let print = Sidecar.fingerprint(of: photo.data)
                var state = EditDocumentState()
                state.dynamicRange = photo.isHDR ? .hdr : .sdr
                state.source = SourceInfo(fingerprint: print, width: Int(photo.size.width), height: Int(photo.size.height))
                let sidecar = Sidecar(photo: url, fingerprint: print, folder: editsFolder).withPast()
                let found = sidecar.load()
                // Draw the preview image now, so the window does not stall when it first appears.
                if case .edits(let saved) = found { _ = photo.proxy(for: saved) } else { _ = photo.proxy(for: state) }
                return (photo, state, sidecar, found, photo.hasLocation)
            }.value
            // Another photo's steps would undo onto this one.
            (areas, isLookingForAreas, parts, isLookingForParts, undoSteps, redoSteps, draggingAmount) = (.finding, false, .finding, false, [], [], nil)
            (self.photo, self.untouched, self.sidecar, state) = (photo, untouched, sidecar, untouched)
            (self.hasLocation, bookmark) = (hasLocation, try? url.bookmarkData(options: .minimalBookmark))
            Self.open.add(self)

            switch found {
            case .nothing: break
            case .edits(let saved):
                state = saved
                state.crop = saved.crop.checked(in: photo.size)
                // Only if its steps lead to these very edits.
                if let history = Self.histories[sidecar.file], history.state == state { (undoSteps, redoSteps) = (history.undo, history.redo) }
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
            keepsPicture = editsFolder == Sidecar.folder
            if keepsPicture { taste = .shared }
            keepPicture()
            Task { subject = await photo.subject.find(in: photo) ? .found : .missing }
            findDepth()
        } catch {
            self.url = nil
            notice = Notice(title: "“\(url.lastPathComponent)” can’t be opened.",
                            text: ((error as? PhotoError) ?? .damaged).text)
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

    func showClippingWhileDragging() { if canEdit { isShowingClipping = true } }

    /// One at a time. A change meanwhile measures again when it is done, so a drag is followed without piling up work.
    func measureHistogram() {
        guard wantsHistogram, photo != nil else { return }
        guard histogramTask == nil else { histogramIsStale = true; return }
        histogramTask = Task { [weak self] in
            while let self, !Task.isCancelled, let photo {
                histogramIsStale = false
                let state = state
                let new = await Task.detached(priority: .utility) { Histogram.measure(photo, state) }.value
                if self.photo === photo { histogram = new }
                guard histogramIsStale, wantsHistogram else { break }
            }
            self?.histogramTask = nil
        }
    }

    /// Ends a drag as one undo step.
    /// `keepsUnchanged` records a step even when nothing changed, for a preset whose choosing or removing must still show.
    func commit(_ name: String, learningFrom base: Taste.Base? = nil, preset: String? = nil, amount: Double? = nil, removed: Step.Removed? = nil, keepsUnchanged: Bool = false) {
        guard let before = beforeChange else { return }
        beforeChange = nil
        guard before != state || keepsUnchanged else { return }
        undoSteps.append(Step(name: name, before: before, after: state, learningFrom: base, amount: amount, preset: preset, removed: removed))
        redoSteps = []
        lastCommit = .now
        save()
    }

    func change(_ name: String, learningFrom base: Taste.Base? = nil, _ body: (inout EditDocumentState) -> Void) {
        commit(name)
        update(body)
        commit(name, learningFrom: base)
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

    static let revertName = "Revert to Original"
    func revert() { change(Self.revertName) { $0 = untouched } }

    static let autoName = "Auto", autoAmountName = "Auto Amount"

    /// How much of the latest Auto applies, 0...1, while nothing else has changed since. Nil otherwise.
    var autoAmount: Double? { autoStep == nil ? nil : draggingAmount ?? undoSteps.last?.amount ?? 1 }

    private var autoStep: Step? {
        guard let step = undoSteps.last(where: { $0.name != Self.autoAmountName }), step.name == Self.autoName else { return nil }
        return step
    }

    /// Live while dragging; `isDone` makes it one undo step, so Undo goes back to the whole of Auto.
    func setAutoAmount(_ amount: Double, isDone: Bool) {
        // Not over another drag or stroke, whose live change the blend would throw away.
        guard canEdit, painting == nil, beforeChange == nil || draggingAmount != nil, let auto = autoStep else { return }
        let amount = amount.isNaN ? 1 : min(max(amount, 0), 1)
        update { $0 = AutoEdit.blend(auto.before, auto.after, amount: amount) }
        guard isDone else { draggingAmount = amount; return }
        commit(Self.autoAmountName, amount: amount)
    }

    func undo() {
        guard painting == nil else { return } // the stroke is not a step yet
        beforeChange.map { state = $0 } // a drag still in progress is dropped
        beforeChange = nil
        guard canEdit, let step = undoSteps.popLast() else { return }
        state = step.before
        redoSteps.append(step)
        save()
        showNote(Self.undid(step), for: 2)
    }

    func redo() {
        guard canEdit, beforeChange == nil, painting == nil, let step = redoSteps.popLast() else { return }
        state = step.after
        undoSteps.append(step)
        save()
        showNote(Self.redid(step), for: 2)
    }

    /// For `go(toStep:)`, which has checked both.
    func move(toStep end: Int, _ new: EditDocumentState) {
        while undoSteps.count > end, let step = undoSteps.popLast() { redoSteps.append(step) }
        while undoSteps.count < end, let step = redoSteps.popLast() { undoSteps.append(step) }
        state = new
        save()
    }

    /// For the welcome screen. Waits until the editing pauses.
    /// ponytail: quitting within that second keeps the picture from before the last change.
    private func keepPicture() {
        pictureTask?.cancel()
        guard keepsPicture, let photo, let url else { return }
        let state = state
        pictureTask = Task {
            try? await Task.sleep(for: .seconds(1))
            await Self.findWhatIsNeeded(state, in: photo)
            if !Task.isCancelled { await RecentPhotos.keepPicture(of: photo, state, for: url, recent: RecentPhotos.all) }
        }
    }

    /// Keeps how far you are from the latest Auto that can still be undone. Undoing it, or going back to the original, takes back what was learned.
    private func learn() {
        guard let photoID = state.source?.fingerprint else { return }
        // A pasted look is another photo's, not a correction to Auto. Removing Auto isn't one either.
        guard let i = undoSteps.lastIndex(where: { $0.learningFrom != nil }), let base = undoSteps[i].learningFrom,
              !undoSteps[i...].contains(where: { $0.name == Self.revertName || $0.name == Self.pasteName || $0.removed == .auto }) else { return taste.forget(photo: photoID) }
        // After Forget What Auto Learned, an Auto from before it doesn't count.
        guard base.generation == taste.generation else { return }
        // A preset is a look, not taste: what its steps changed is left out.
        var kept = state.globalAdjustments
        for step in undoSteps[(i + 1)...] where step.preset != nil || step.removed == .preset {
            for (slider, _) in Taste.sliders { kept[keyPath: slider] -= step.after.globalAdjustments[keyPath: slider] - step.before.globalAdjustments[keyPath: slider] }
        }
        taste.keep(Taste.Sample(photo: photoID, features: Taste.features(base.facts), offset: Taste.offset(kept: kept, base: base),
                                local: Taste.localOffsets(kept: state.localEdits, base: base)))
    }

    private func save() {
        learn()
        followPhoto()
        keepPicture()
        if let sidecar { Self.histories[sidecar.file] = History(state: state, undo: undoSteps, redo: redoSteps) }
        sidecar?.save(state) { [weak self] in
            Task { @MainActor in
                guard let self, self.url != nil else { return }
                self.notice = Notice(title: "Unable to save changes.",
                                     text: "Photopus can’t write to its folder in Application Support. Check that there is free space on your Mac.")
            }
        }
    }

    // MARK: Moved photos

    /// If the photo is no longer where it was, finds it again. From then on its edits are saved for the new place.
    func followPhoto() {
        guard let url, let sidecar, let bookmark, !FileManager.default.fileExists(atPath: url.path) else { return }
        var isStale = false, place = FileManager.URLRelationship.other
        guard let new = try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting], bookmarkDataIsStale: &isStale).standardizedFileURL,
              FileManager.default.fileExists(atPath: new.path) else { return }
        // In the Trash it counts as deleted, and keeps its old place.
        try? FileManager.default.getRelationship(&place, of: .trashDirectory, in: [], toItemAt: new)
        guard place != .contains else { return }
        self.sidecar = sidecar.moved(to: new)
        self.url = new
        self.bookmark = try? new.bookmarkData(options: .minimalBookmark)
    }

    // MARK: Export

    /// Every export still being written, in all windows. Quitting waits for them.
    static var exports: [UUID: Task<Void, any Error>] = [:]
    /// Originals of open photos, which an export must not replace.
    private static let open = NSHashTable<Editor>.weakObjects()

    /// Whether another window already has this photo.
    static func isOpen(_ url: URL) -> Bool { open.allObjects.contains { $0.url == url.standardizedFileURL } }

    /// Its window moved on to another photo. Tasks still holding it must not make it count as open, or keep measuring.
    func close() {
        isClosed = true
        Self.open.remove(self)
        wantsHistogram = false
        histogramTask?.cancel()
        noteTask?.cancel()
        exportedTask?.cancel()
    }

    /// Exports the edits as they are now. Later changes do not get in.
    func export(to target: URL, _ settings: ExportSettings = ExportSettings()) async {
        guard let photo, !isExporting else { return }
        Self.open.allObjects.forEach { $0.followPhoto() }
        isExporting = true
        let state = state, originals = Self.open.allObjects.compactMap(\.url), earlier = Array(Self.exports.values), id = UUID()
        let task = Task.detached(priority: .userInitiated) {
            // One at a time, because each needs a lot of memory.
            for export in earlier { _ = await export.result }
            try Task.checkCancellation()
            await Self.findWhatIsNeeded(state, in: photo)
            try Renderer.shared.write(photo, state, settings, to: target, protecting: originals)
        }
        (exportTask, Self.exports[id]) = (task, task)
        let result = await task.result
        Self.exports[id] = nil
        canvas?.needsDisplay = true // drawing frees the full-size images the export needed
        if !showsExport { releasePrepared() }
        guard exportTask == task else { return } // cancelled
        (exportTask, isExporting) = (nil, false)
        switch result {
        case .success:
            showsExport = false
            showExported(target)
        case .failure(let error): notice = Notice(title: "Unable to export the photo.", text: ExportError.text(error, target: target))
        }
    }

    private func showExported(_ url: URL) {
        exportedTask?.cancel()
        exported = url
        AccessibilityNotification.Announcement("Exported \(url.lastPathComponent)").post()
        exportedTask = Task {
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled { exported = nil }
        }
    }

    /// What Share sends: the edits as they are now.
    var shared: SharedPhoto? {
        guard let photo, let url else { return nil }
        return SharedPhoto(editor: self, photo: photo, name: url.deletingPathExtension().lastPathComponent + " Edited")
    }

    /// Without this, exporting right after opening would miss the subject, or the sky.
    nonisolated static func findWhatIsNeeded(_ state: EditDocumentState, in photo: Photo) async {
        let isAuto = state.lensBlur.isActive && state.lensBlur.mode == .auto
        if isAuto || state.addsHaze { _ = await photo.depth.find(in: photo) }
        if isAuto || state.localEdits.contains(where: \.mask.needsSubject) { _ = await photo.subject.find(in: photo) }
        if state.localEdits.contains(where: \.mask.needsAreas) { _ = await photo.areas.find(in: photo) }
        if state.localEdits.contains(where: \.mask.needsParts) { _ = await photo.areas.findParts(in: photo) }
    }

    /// Works out the edits while the user is still choosing a format and a name. Then only writing the file is left.
    private func prepareExport() {
        guard let photo else { return }
        let state = state, earlier = Array(Self.exports.values)
        preparing = Task.detached(priority: .userInitiated) {
            for export in earlier { _ = await export.result }
            await Self.findWhatIsNeeded(state, in: photo)
            if !Task.isCancelled { _ = photo.prepare(state) }
        }
    }

    private func releasePrepared() {
        let last = preparing
        last?.cancel()
        preparing = nil
        guard let photo else { return }
        Task.detached { await last?.value; photo.releasePrepared() }
    }

    /// Closes the sheet at once. Core Image cannot stop halfway, so the result is thrown away when it is ready.
    func cancelExport() {
        exportTask?.cancel()
        (exportTask, isExporting, showsExport) = (nil, false, false)
    }
}
