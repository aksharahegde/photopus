import CoreImage
import SwiftUI

/// The first card of the Effects tab, from docs/presets-ui.md: this photo with each preset, and an Amount while one is applied.
struct PresetsCard: View {
    let editor: Editor
    @AppStorage("presets.group") private var group = "All"
    @AppStorage("presets.showsAll") private var showsAll = false
    /// Redraws when you save or delete a preset of your own.
    @AppStorage(Preset.mineKey) private var mine = Data()
    @State private var pictures: [String: CGImage] = [:]
    /// What `pictures` show, so a drag that ends with nothing changed underneath draws nothing.
    @State private var drawn: PictureKey?
    @State private var hovering: Task<Void, Never>?
    @State private var hovered: String?
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    /// Original's key in `pictures`.
    private static let original = ""
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 8, alignment: .top), count: 3)

    var body: some View {
        let applied = editor.appliedPreset
        HStack {
            Text("Presets")
            Spacer()
            Picker("Group", selection: $group) {
                Text("All").tag("All")
                Divider()
                ForEach(Preset.groups, id: \.self) { Text($0.rawValue).tag($0.rawValue) }
            }
            .labelsHidden()
            .fixedSize()
            Button("Save as Preset…", systemImage: "plus") { editor.showsSavePreset = true }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help("Save the whole-photo sliders as a preset")
            if applied != nil {
                Button("Reset Preset", systemImage: "arrow.uturn.backward") { editor.removePreset() }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help("Reset Preset")
            }
        }
        VStack(spacing: 8) {
            LazyVGrid(columns: columns, spacing: 8) {
                ForEach(shown, id: \.self) { id in tile(id, isSelected: (applied?.id ?? Self.original) == id) }
            }
            .focusable()
            .focusEffectDisabled()
            .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
                move(by: [.leftArrow: -1, .rightArrow: 1, .upArrow: -3, .downArrow: 3][press.key] ?? 0)
                return .handled
            }
            .onExitCommand { editor.removePreset() }
            // Leaving the grid, gaps included, shows the real photo at once.
            .onHover { if !$0 { hover(nil, false) } }
            if isCollapsible {
                Button(showsAll ? "Show Less" : "Show All") { showsAll.toggle() }
                    .buttonStyle(.link)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .task(id: pictureKey) { await drawPictures() }
        .onDisappear { hover(nil, false) }
        if let amount = editor.presetAmount {
            AmountSlider(amount: amount, name: "Preset Amount", help: "How much of the preset applies",
                         current: { editor.presetAmount }, set: editor.setPresetAmount)
        }
    }

    // MARK: Tiles

    /// Preset ids in grid order, Original first.
    private var visible: [String] {
        _ = mine
        // After the last of yours is deleted, Mine has nothing to show.
        let group = Preset.groups.contains { $0.rawValue == group } ? group : "All"
        return [Self.original] + Preset.shown.filter { group == "All" || $0.group.rawValue == group }.map(\.id)
    }

    private var isCollapsible: Bool { visible.count > 6 }
    private var shown: [String] { isCollapsible && !showsAll ? Array(visible.prefix(6)) : visible }

    private func tile(_ id: String, isSelected: Bool) -> some View {
        let preset = Preset.named(id), name = preset?.name ?? "Original"
        return Button {
            if let preset { editor.choosePreset(preset) } else { editor.removePreset() }
        } label: {
            VStack(spacing: 3) {
                Color.secondary.opacity(0.15)
                    .aspectRatio(1, contentMode: .fit)
                    .overlay {
                        if let picture = pictures[id] { Image(decorative: picture, scale: 2).resizable().scaledToFill() }
                    }
                    .clipShape(.rect(cornerRadius: 6))
                    .overlay {
                        if isSelected { RoundedRectangle(cornerRadius: 6).strokeBorder(Color.accentColor, lineWidth: contrast == .increased || reduceTransparency ? 3 : 2) }
                    }
                Text(name)
                    .font(.caption)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(isSelected ? .primary : .secondary)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hover(id, $0) }
        .contextMenu {
            if preset?.group == .mine {
                Button("Delete Preset", role: .destructive) {
                    if editor.previewedPreset == id { editor.previewedPreset = nil }
                    Preset.delete(id)
                }
            }
        }
        .focusable(false) // the grid is one focus stop
        .help(preset?.help ?? "The photo without a preset")
        .accessibilityLabel(preset == nil ? "Original" : "\(name), preset")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// Shows the look on the canvas after a short rest, so sweeping across the grid doesn't flash every one,
    /// and moving from one tile to the next doesn't flash the real photo in between.
    private func hover(_ id: String?, _ isInside: Bool) {
        if isInside { hovered = id } else if id == nil || hovered == id { hovered = nil }
        hovering?.cancel()
        guard id != nil else { editor.previewedPreset = nil; return }
        hovering = Task {
            try? await Task.sleep(for: .seconds(0.15))
            if !Task.isCancelled { editor.previewedPreset = hovered }
        }
    }

    /// Arrow keys move the selection through the visible tiles and apply it, like the filters in Photos.
    private func move(by step: Int) {
        // Not from a preset the group or Show All hides.
        let ids = shown
        guard let now = ids.firstIndex(of: editor.appliedPreset?.id ?? Self.original) else { return }
        let next = min(max(now + step, 0), ids.count - 1)
        guard next != now else { return }
        if let preset = Preset.named(ids[next]) { editor.choosePreset(preset) } else { editor.removePreset() }
    }

    // MARK: Pictures

    private struct PictureKey: Equatable {
        var photo: ObjectIdentifier?
        var base: EditDocumentState
        var isDragging: Bool
        var mine: Data
    }

    private var pictureKey: PictureKey { PictureKey(photo: editor.photo.map(ObjectIdentifier.init), base: thumbnailBase, isDragging: editor.isDragging, mine: mine) }

    /// What every tile starts from. Lens blur is left out: no preset touches it, and it is the slow part.
    private var thumbnailBase: EditDocumentState {
        var base = editor.presetBase
        base.lensBlur.enabled = false
        return base
    }

    /// One after another off the main thread, never during a drag. The old pictures stay until new ones are ready.
    private func drawPictures() async {
        let key = pictureKey
        guard !key.isDragging, let photo = editor.photo, key != drawn else { return }
        if drawn?.photo != key.photo {
            pictures = [:] // another photo's pictures would mislead
        } else {
            try? await Task.sleep(for: .milliseconds(300))
        }
        let base = key.base
        for preset in [nil] + Preset.shown {
            let state = preset?.apply(to: base) ?? base
            let picture = await Task.detached(priority: .utility) { Self.picture(photo, state) }.value
            guard !Task.isCancelled else { return }
            pictures[preset?.id ?? Self.original] = picture
        }
        drawn = key
    }

    /// 160 pixels on the long edge: 80 points on a Retina screen.
    nonisolated static func picture(_ photo: Photo, _ state: EditDocumentState) -> CGImage? {
        Renderer.$isBackground.withValue(true) {
            let image = Renderer.shared.finished(photo, state, size: .preview, headroom: 1), extent = image.extent
            let scale = min(160 / max(extent.width, extent.height), 1)
            let small = image.transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
                .applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: scale])
            let rect = CGRect(x: 0, y: 0, width: max(1, (extent.width * scale).rounded(.down)), height: max(1, (extent.height * scale).rounded(.down)))
            return Renderer.shared.background.createCGImage(small, from: rect, format: .RGBA8, colorSpace: Renderer.displayP3)
        }
    }
}

/// Save as Preset…: asks for a name. From the Presets card and Image ▸ Presets. See docs/phases/phase-41.md.
struct SavePresetAlert: ViewModifier {
    @Bindable var editor: Editor
    @State private var name = ""

    func body(content: Content) -> some View {
        content.alert("Save as Preset", isPresented: $editor.showsSavePreset) {
            TextField("Name", text: $name)
            Button("Save") {
                let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
                if !name.isEmpty { Preset.save(name, from: editor.state) }
                self.name = ""
            }
            .keyboardShortcut(.defaultAction)
            Button("Cancel", role: .cancel) { name = "" }
        } message: {
            Text("Keeps the whole-photo sliders and colour wheels, the vignette and the black & white style. Local edits and the crop stay with this photo.")
        }
    }
}
