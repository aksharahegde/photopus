import SwiftUI

struct ExportSheet: View {
    let editor: Editor

    @State private var settings = ExportSettings.last
    @State private var isSlow = false

    private var canBeHDR: Bool { editor.isHDR && settings.format.canBeHDR }
    private var hasLocation: Bool { editor.hasLocation }

    var body: some View {
        Form {
            Section {
                Picker("Format", selection: $settings.format) {
                    ForEach(ExportSettings.Format.allCases, id: \.self) { Text($0.name) }
                }
                if settings.format.hasQuality {
                    LabeledContent("Quality") {
                        HStack {
                            Slider(value: $settings.quality, in: 0...100) { Text("Quality") }.labelsHidden()
                            Text(settings.quality, format: .number.precision(.fractionLength(0))).monospacedDigit().frame(width: 28, alignment: .trailing)
                                .accessibilityHidden(true)
                        }
                    }
                }
                Picker("Color Profile", selection: $settings.profile) {
                    Text("Display P3").tag(ExportSettings.Profile.displayP3)
                    Text("sRGB").tag(ExportSettings.Profile.sRGB)
                }
                Toggle("HDR", isOn: .init(get: { canBeHDR && settings.hdr }, set: { settings.hdr = $0 })).disabled(!canBeHDR)
            }
            Section {
                Picker("Size", selection: $settings.size) {
                    Text("Full Size").tag(ExportSettings.Size.full)
                    Text("Large").tag(ExportSettings.Size.large)
                    Text("Medium").tag(ExportSettings.Size.medium)
                    Text("Custom…").tag(ExportSettings.Size.custom)
                }
                if settings.size == .custom { TextField("Longest Edge", value: $settings.customEdge, format: .number.grouping(.never)) }
                Toggle("Include Location", isOn: .init(get: { hasLocation && settings.includesLocation }, set: { settings.includesLocation = $0 })).disabled(!hasLocation)
            } footer: {
                if let photo = editor.photo {
                    let size = settings.pixels(for: Renderer.fullSize(photo, editor.state))
                    Text("\(Int(size.width)) × \(Int(size.height)) pixels").foregroundStyle(.secondary).monospacedDigit()
                }
            }
            if isSlow { ProgressView().progressViewStyle(.linear).accessibilityLabel("Exporting") }
        }
        .formStyle(.grouped)
        .disabled(editor.isExporting)
        .frame(width: 420)
        .fixedSize(horizontal: false, vertical: true)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { editor.cancelExport() } }
            ToolbarItem(placement: .confirmationAction) { Button("Export…", action: choose).disabled(editor.isExporting) }
        }
        .task(id: editor.isExporting) {
            isSlow = false
            try? await Task.sleep(for: .seconds(1))
            isSlow = editor.isExporting && !Task.isCancelled
        }
        .alert(editor.notice?.title ?? "", isPresented: .init(get: { editor.notice != nil }, set: { if !$0 { editor.notice = nil } })) {
            Button("OK") {}
        } message: { Text(editor.notice?.text ?? "") }
    }

    private func choose() {
        guard let url = editor.url else { return }
        // Ends typing in the size field first.
        NSApp.keyWindow?.makeFirstResponder(nil)
        ExportSettings.last = settings
        let panel = NSSavePanel()
        panel.allowedContentTypes = [settings.format.type]
        panel.nameFieldStringValue = url.deletingPathExtension().lastPathComponent + " Edited"
        if panel.runModal() == .OK, let target = panel.url {
            let settings = settings
            Task { await editor.export(to: target, settings) }
        }
    }
}
