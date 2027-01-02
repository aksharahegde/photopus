import SwiftUI

@main
struct PhotopusApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        WindowGroup(for: URL.self) { $url in
            EditorWindow(url: $url)
        }
        .defaultSize(width: 1280, height: 800)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) { FileCommands() }
            CommandGroup(replacing: .undoRedo) { UndoCommands() }
            CommandGroup(after: .pasteboard) { EditCommands() }
            CommandGroup(replacing: .importExport) { ExportCommand() }
            CommandGroup(before: .toolbar) { ViewCommands() }
            CommandMenu("Image") { ImageCommands() }
            // There is no help book, and the standard item would only say so.
            CommandGroup(replacing: .help) { HelpCommands() }
            ToolbarCommands()
            InspectorCommands()
        }
        Settings { SettingsView() }
        Window("Keyboard Shortcuts", id: ShortcutsView.windowID) { ShortcutsView() }
            .windowResizability(.contentSize)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Finishes exports first. If one fails, the app stays open to say so.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let running = Array(Editor.exports.values)
        guard !running.isEmpty else { return .terminateNow }
        Task {
            var isFine = true
            for export in running { if case .failure(let error) = await export.result, !(error is CancellationError) { isFine = false } }
            sender.reply(toApplicationShouldTerminate: isFine)
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) { Sidecar.waitForSaves() }
}

private struct HelpCommands: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Keyboard Shortcuts") { openWindow(id: ShortcutsView.windowID) }.keyboardShortcut("/")
    }
}

private struct FileCommands: View {
    @FocusedValue(\.editor) private var editor
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Open…") { PhotoOpener.choose(from: editor, openWindow) }.keyboardShortcut("o")
        // Reading the photo refreshes this list after each one opens.
        let _ = editor?.photo
        let recent = NSDocumentController.shared.recentDocumentURLs
        Menu("Open Recent") {
            ForEach(recent, id: \.self) { url in
                Button(url.lastPathComponent) { PhotoOpener.open([url], from: editor, openWindow) }
            }
            Divider()
            Button("Clear Menu") { RecentPhotos.clear() }.disabled(recent.isEmpty)
        }
        Divider()
        Button("Previous Photo") { Task { await editor?.goToNeighbour(-1) } }.keyboardShortcut("[").disabled(editor?.photo == nil)
        Button("Next Photo") { Task { await editor?.goToNeighbour(1) } }.keyboardShortcut("]").disabled(editor?.photo == nil)
    }
}

struct EditCommands: View {
    @FocusedValue(\.editor) private var editor

    var body: some View {
        Divider()
        Button("Copy Edits") { editor?.copyEdits() }
            .keyboardShortcut("c", modifiers: [.command, .shift])
            .disabled(editor?.photo == nil)
        Button("Paste Edits") { editor?.pasteEdits() }
            .keyboardShortcut("v", modifiers: [.command, .shift])
            .disabled(editor?.canEdit != true)
        Button("Duplicate Edit") { if let id = editor?.shownID { editor?.duplicateEdit(id) } }
            .keyboardShortcut("d")
            .disabled(editor?.shownID == nil)
        Button("Delete Edit") {
            if !Self.deleteInText(NSApp.keyWindow?.firstResponder), let id = editor?.shownID { editor?.deleteEdit(id) }
        }
        .keyboardShortcut(.delete, modifiers: [])
        // In History, Delete removes the change pointed at.
        .disabled(editor?.shownID == nil || editor?.historyPlace != nil)
    }

    /// While a name or number is being typed, Delete belongs to the text.
    static func deleteInText(_ responder: NSResponder?) -> Bool {
        guard let text = responder as? NSText else { return false }
        text.doCommand(by: #selector(NSResponder.deleteBackward))
        return true
    }
}

private struct UndoCommands: View {
    @FocusedValue(\.editor) private var editor

    var body: some View {
        Button("Undo" + (editor?.undoSteps.last.map { " " + $0.name } ?? "")) {
            if !forwardToText("undo:") { editor?.undo() }
        }
        .keyboardShortcut("z")
        .disabled(editor?.undoSteps.isEmpty != false)
        Button("Redo" + (editor?.redoSteps.last.map { " " + $0.name } ?? "")) {
            if !forwardToText("redo:") { editor?.redo() }
        }
        .keyboardShortcut("z", modifiers: [.command, .shift])
        .disabled(editor?.redoSteps.isEmpty != false)
        Button("History…") { editor?.toggleHistory() }
            .keyboardShortcut("z", modifiers: [.command, .option])
            .disabled(editor?.hasHistory != true)
    }

    /// While a number is being typed, undo belongs to the text.
    private func forwardToText(_ action: String) -> Bool {
        NSApp.keyWindow?.firstResponder is NSText && NSApp.sendAction(Selector((action)), to: nil, from: nil)
    }
}

private struct ExportCommand: View {
    @FocusedValue(\.editor) private var editor

    var body: some View {
        Button("Export…") { editor?.showsExport = true }
            .keyboardShortcut("e", modifiers: [.command, .shift])
            .disabled(editor?.photo == nil || editor?.isExporting == true)
        if let shared = editor?.shared {
            ShareLink(item: shared, preview: SharePreview(shared.name + ".jpg")).disabled(editor?.canEdit != true)
        } else {
            Button("Share") {}.disabled(true)
        }
    }
}

private struct ImageCommands: View {
    @FocusedValue(\.editor) private var editor

    var body: some View {
        Toggle("Adjust", isOn: tab(.adjust)).keyboardShortcut("a", modifiers: []).disabled(editor?.photo == nil)
        Toggle("Effects", isOn: tab(.effects)).keyboardShortcut("e", modifiers: []).disabled(editor?.photo == nil)
        Toggle("Crop", isOn: tab(.crop)).keyboardShortcut("c", modifiers: []).disabled(editor?.photo == nil)
        Divider()
        Button("Auto") { editor?.auto() }.disabled(editor?.canAuto != true)
        Button("Auto Crop") { editor?.autoCrop() }.disabled(editor?.canAutoCrop != true)
        Button("Describe an Edit…") { editor?.openDescribe() }.keyboardShortcut("k").disabled(editor?.canDescribe != true)
        @Bindable var taste = Taste.Memory.shared
        Toggle("Auto Learns From My Edits", isOn: $taste.isOn)
        Button("Forget What Auto Learned") { Taste.Memory.shared.forgetAll() }.disabled(Taste.Memory.shared.taste.samples.isEmpty)
        Menu("Presets") {
            ForEach(Preset.groups, id: \.self) { group in
                Section(group.rawValue) {
                    ForEach(Preset.shown.filter { $0.group == group }) { preset in
                        Toggle(preset.name, isOn: Binding(get: { editor?.appliedPreset == preset }, set: { _ in editor?.choosePreset(preset) }))
                    }
                }
            }
            Divider()
            Button("Remove Preset") { editor?.removePreset() }.disabled(editor?.appliedPreset == nil)
            Button("Save as Preset…") { editor?.showsSavePreset = true }
        }
        .disabled(editor?.canEdit != true)
        Menu("Add Edit") { AddEditItems(editor: editor, hasShortcut: true) }.disabled(editor?.canEdit != true)
        Button("Reset Selected Edit") { editor?.resetEdit(editor?.selectedID) }
            .disabled(editor?.canEdit != true || editor?.tab != .adjust || editor?.outline.changed(editor?.selectedID).isEmpty != false)
        Button("Move Edit Up") { if let id = editor?.shownID { editor?.moveEdit(id, by: -1) } }
            .keyboardShortcut(.upArrow, modifiers: [.command, .option])
            .disabled(editor?.shownID == nil || editor?.shownID == editor?.outline.edits.first?.id)
        Button("Move Edit Down") { if let id = editor?.shownID { editor?.moveEdit(id, by: 1) } }
            .keyboardShortcut(.downArrow, modifiers: [.command, .option])
            .disabled(editor?.shownID == nil || editor?.shownID == editor?.outline.edits.last?.id)
        Divider()
        Button("Revert to Original") { editor?.askToRevert() }
            .disabled(editor?.canEdit != true || editor?.isEdited != true)
    }

    private func tab(_ tab: Editor.Tab) -> Binding<Bool> { Binding(get: { editor?.tab == tab }, set: { _ in editor?.tab = tab }) }
}

private struct ViewCommands: View {
    @FocusedValue(\.editor) private var editor
    @AppStorage(HistogramView.key) private var showsHistogram = true

    var body: some View {
        Group {
            Toggle("Show Original", isOn: bind(\.showsOriginal))
            Toggle("Before & After", isOn: editor?.showsSplit ?? .constant(false)).keyboardShortcut("y", modifiers: []).disabled(editor?.tab == .crop)
            Toggle("Show Mask", isOn: bind(\.showsMask)).keyboardShortcut("o", modifiers: []).disabled(editor?.shownID == nil)
            Toggle("Show Clipping", isOn: bind(\.showsClipping)).keyboardShortcut("j", modifiers: [])
            Toggle("Show Histogram", isOn: $showsHistogram)
            Toggle("Show HDR Overlay", isOn: bind(\.showsHDROverlay)).keyboardShortcut("h", modifiers: []).disabled(editor?.isHDR != true)
            Toggle("Preview in SDR", isOn: bind(\.previewsSDR)).disabled(editor?.isHDR != true)
            Divider()
            Button("Zoom In") { editor?.canvas?.zoom(by: 1.5) }.keyboardShortcut("+")
            Button("Zoom Out") { editor?.canvas?.zoom(by: 1 / 1.5) }.keyboardShortcut("-")
            Button("Actual Size") { editor?.canvas?.animateZoom(to: 1) }.keyboardShortcut("0")
            Button("Zoom to Fit") { editor?.canvas?.zoomToFit() }.keyboardShortcut("9")
            Button("Fit or 100%") { editor?.canvas?.toggleFit() }.keyboardShortcut("z", modifiers: [])
            Divider()
        }
        .disabled(editor?.photo == nil)
    }

    private func bind(_ path: ReferenceWritableKeyPath<Editor, Bool>) -> Binding<Bool> {
        Binding(get: { editor?[keyPath: path] ?? false }, set: { editor?[keyPath: path] = $0 })
    }
}
