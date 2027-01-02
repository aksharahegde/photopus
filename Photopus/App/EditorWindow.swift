import SwiftUI
import UniformTypeIdentifiers

/// One window: the welcome screen, or one photo.
struct EditorWindow: View {
    @Binding var url: URL?

    @State private var editor = Editor()
    @State private var isDropTarget = false
    @State private var isSlow = false
    @AppStorage("showsInspector") private var showsInspector = true
    @Environment(\.openWindow) private var openWindow
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        canvas
            .frame(minWidth: 500, minHeight: 500)
            .inspector(isPresented: .init(get: { showsInspector && editor.photo != nil }, set: { if editor.photo != nil { showsInspector = $0 } })) {
                // An overlay, so the panel's size does not depend on what is inside. Otherwise macOS measures every row again whenever a number changes.
                Color.clear.overlay {
                    switch editor.tab {
                    case .adjust: InspectorView(editor: editor)
                    case .effects: EffectsView(editor: editor)
                    case .crop: CropInspector(editor: editor)
                    }
                }
                .inspectorColumnWidth(min: 270, ideal: 300, max: 360)
            }
            .toolbar(id: "editor") { EditorToolbar(editor: editor, showsInspector: $showsInspector) }
            .frame(minWidth: 900, minHeight: 600)
            .preferredColorScheme(.dark)
            .navigationTitle(editor.url?.lastPathComponent ?? "Photopus")
            .navigationSubtitle(editor.isEdited ? "Edited" : "")
            // Menu commands rest while the export sheet is open.
            .focusedSceneValue(\.editor, editor.showsExport ? nil : editor)
            .background { Color.clear.modifier(SavePresetAlert(editor: editor)) }
            .sheet(isPresented: $editor.showsExport) { ExportSheet(editor: editor).interactiveDismissDisabled() }
            .dropDestination(for: URL.self) { urls, _ in
                PhotoOpener.open(urls, from: editor, openWindow)
                return !urls.isEmpty
            } isTargeted: { isDropTarget = $0 }
            // An open window takes files from Finder. Otherwise macOS makes an extra empty window for each one.
            .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
            .onOpenURL { PhotoOpener.open([$0], from: editor, openWindow) }
            .task(id: url) {
                guard let url else { return }
                await editor.load(url)
                // It could not be opened, so this is a welcome window again.
                if editor.photo == nil, !Task.isCancelled { self.url = nil }
            }
            // Previous or Next Photo: a fresh editor, so nothing of the last photo stays.
            .onChange(of: editor.wantsURL) { _, new in if let new { go(to: new) } }
            // After a move, this window still belongs to the same photo.
            .onChange(of: editor.url) { if let new = editor.url { url = new } }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in editor.followPhoto() }
            .task(id: editor.isLoading) {
                isSlow = false
                try? await Task.sleep(for: .seconds(0.5))
                isSlow = editor.isLoading && !Task.isCancelled
            }
            .alert(editor.notice?.title ?? "", isPresented: .init(get: { editor.notice != nil && !editor.showsExport }, set: { if !$0 { editor.notice = nil } }),
                   presenting: editor.notice) { notice in
                switch notice.choice {
                case .acknowledge: Button("OK") {}
                case .otherPhoto(let saved):
                    Button("Start Fresh") { editor.startFresh() }.keyboardShortcut(.defaultAction)
                    Button("Apply Anyway") { editor.applyAnyway(saved) }
                case .revert:
                    Button("Revert", role: .destructive) { editor.revert() }
                    Button("Cancel", role: .cancel) {}
                }
            } message: { Text($0.text) }
    }

    /// Loads into a fresh editor first, so the panel and photo don't flash, and a photo that can't be opened leaves this one here.
    private func go(to new: URL) {
        let old = editor
        guard !Editor.isOpen(new) else { old.wantsURL = nil; return openWindow(value: new) }
        Task {
            let next = Editor()
            if old.tab != .crop { next.tab = old.tab }
            (next.canvasSize, next.canvasBacking, next.wantsHistogram) = (old.canvasSize, old.canvasBacking, old.wantsHistogram)
            await next.load(new)
            old.wantsURL = nil
            guard next.photo != nil, editor === old else {
                if let notice = next.notice { old.notice = notice }
                return
            }
            old.close()
            editor = next
            url = new // the window's photo; the load above already happened, so its task does nothing
        }
    }

    /// The photo and everything over it.
    private var canvas: some View {
        CanvasView(editor: editor)
            .accessibilityLabel(editor.photo == nil ? "Empty canvas" : "Photo")
            // Under the handles, so a gradient or crop handle on the line still moves.
            .overlay { if let split = editor.drawnSplit, editor.photo != nil { SplitDivider(editor: editor, split: split) } }
            .overlay { MaskHandles(editor: editor) }
            .overlay { if url == nil, editor.photo == nil, !editor.isLoading { WelcomeView(editor: editor, isDropTarget: isDropTarget) } }
            .overlay { if isSlow { ProgressView() } }
            .overlay { if isDropTarget { Rectangle().strokeBorder(Color.accentColor, lineWidth: 3) } }
            .overlay(alignment: .top) { badge }
            // Without its button in the toolbar, History hangs here.
            .overlay(alignment: .topTrailing) {
                Color.clear.frame(width: 1, height: 1).padding(.trailing, 60)
                    .popover(isPresented: editor.showsHistory(in: .canvas), arrowEdge: .bottom) { HistoryView(editor: editor) }
            }
            .overlay(alignment: .bottom) { if editor.photo != nil, editor.tab == .crop { CropBar(editor: editor) } else { ExportedBar(editor: editor) } }
            .overlay(alignment: .bottomLeading) { if editor.photo != nil, editor.tab != .crop { ZoomIndicator(editor: editor) } }
            .overlay(alignment: .top) { if editor.showsDescribe, editor.photo != nil { DescribeField(editor: editor) } }
    }

    private var previewedStep: String? {
        if let row = editor.previewedRemoval { return "Without " + row.name }
        guard let end = editor.previewedStep, end != editor.undoSteps.count else { return nil }
        return "Previewing " + (editor.name(ofStep: end) ?? "When Opened")
    }

    @ViewBuilder private var badge: some View {
        let text = editor.showsOriginal ? "Original" : previewedStep ?? editor.previewedPreset.map { "Previewing " + (Preset.named($0)?.name ?? "Original") } ?? (editor.previewsSDR && editor.isHDR ? "SDR Preview" : editor.showsFocusHint && editor.canFocus ? "Click to change focus" : editor.note ?? (editor.showsNothingToDo ? Editor.nothingToDo : nil))
        ZStack {
            if let text, editor.photo != nil {
                Text(text)
                    .font(.callout)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .glassEffect(.regular, in: .capsule)
                    .overlay { if contrast == .increased { Capsule().strokeBorder(.primary, lineWidth: 1) } }
                    .padding(.top, 12)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.15), value: text)
        .allowsHitTesting(false)
    }
}

/// Every way of opening a photo ends here, so each photo has exactly one window.
@MainActor enum PhotoOpener {
    static func choose(from editor: Editor?, _ openWindow: OpenWindowAction) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK { open(panel.urls, from: editor, openWindow) }
    }

    static func open(_ urls: [URL], from editor: Editor?, _ openWindow: OpenWindowAction) {
        for url in urls where url.isFileURL { openWindow(value: url.standardizedFileURL) }
        // An empty welcome window has done its job. SwiftUI brings the window that received the file
        // forward again right after this, so close it on the next turn.
        if let editor, editor.url == nil, urls.contains(where: \.isFileURL) {
            DispatchQueue.main.async { editor.canvas?.window?.close() }
        }
    }
}

extension FocusedValues {
    @Entry var editor: Editor?
}
