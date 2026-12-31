import SwiftUI

/// What a window without a photo shows: recent photos, or the octopus if there are none.
struct WelcomeView: View {
    let editor: Editor
    let isDropTarget: Bool

    @State private var recent = RecentPhotos.all
    @State private var selection: URL?
    @State private var isIrisOpen = false
    @Environment(\.openWindow) private var openWindow
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if isDropTarget || recent.isEmpty { hero.transition(.opacity) } else { recentPhotos.transition(.opacity) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.15), value: isDropTarget)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refresh() }
        .onReceive(NotificationCenter.default.publisher(for: RecentPhotos.cleared)) { _ in refresh() }
    }

    private var hero: some View {
        VStack(spacing: 0) {
            PhotopusMark(width: 148, isOpen: !reduceMotion && (isDropTarget || isIrisOpen))
                .animation(.easeInOut(duration: 0.3), value: isDropTarget || isIrisOpen)
            Text(isDropTarget ? "Drop to Open" : "Photopus")
                .font(.title.bold())
                .padding(.top, 24)
            // Keeps its place during a drag, so the octopus does not jump.
            Group {
                Text("Drag in a photo to start.\nYour original is never changed.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.top, 8)
                openButton.padding(.top, 24)
            }
            .opacity(isDropTarget ? 0 : 1)
            .accessibilityHidden(isDropTarget)
        }
        .task {
            guard !isDropTarget else { return }
            try? await Task.sleep(for: .seconds(0.3))
            isIrisOpen = true
            try? await Task.sleep(for: .seconds(0.35))
            isIrisOpen = false
        }
    }

    private var openButton: some View {
        Button("Open…") { PhotoOpener.choose(from: editor, openWindow) }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            // With a photo selected, Return opens that one.
            .keyboardShortcut(selection == nil ? .defaultAction : nil)
    }

    private var recentPhotos: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                PhotopusMark(width: 32)
                Text("Recent Photos").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Spacer()
                openButton
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 14)
            RecentGrid(recent: $recent, selection: $selection, open: open)
        }
    }

    private func refresh() {
        let new = RecentPhotos.all
        if new != recent { recent = new }
    }

    private func open(_ url: URL) { PhotoOpener.open([url], from: editor, openWindow) }
}

/// One click selects and a double-click opens, as in Finder.
struct RecentGrid: View {
    @Binding var recent: [URL]
    @Binding var selection: URL?
    let open: (URL) -> Void
    @FocusState private var isFocused: Bool

    var body: some View {
        GeometryReader { space in
            let columns = max(2, Int(space.size.width / 230))
            ScrollViewReader { scroll in
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(spacing: 14), count: columns), spacing: 24) {
                        ForEach(recent, id: \.self) { url in
                            // A button and not a tap gesture, which can miss single clicks inside a scroll view.
                            Button {
                                (selection, isFocused) = (url, true)
                                if let event = NSApp.currentEvent, event.type == .leftMouseUp, event.clickCount == 2 { open(url) }
                            } label: {
                                RecentPhoto(url: url, isSelected: selection == url) { recent.removeAll { $0 == url } }
                            }
                            .buttonStyle(.plain)
                            .focusable(false)
                            .contextMenu {
                                Button("Open") { open(url) }
                                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                            }
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(url.lastPathComponent)
                            .accessibilityAddTraits(selection == url ? [.isButton, .isSelected] : .isButton)
                            .accessibilityAction { open(url) }
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.vertical, 8)
                }
                .focusable()
                .focusEffectDisabled()
                .focused($isFocused)
                .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
                    guard press.modifiers.isDisjoint(with: [.command, .option, .control, .shift]) else { return .ignored }
                    let step = switch press.key { case .leftArrow: -1; case .rightArrow: 1; case .upArrow: -columns; default: columns }
                    let index = RecentPhotos.index(from: selection.flatMap(recent.firstIndex), by: step, count: recent.count)
                    selection = index.map { recent[$0] }
                    if let selection { scroll.scrollTo(selection) }
                    return .handled
                }
                .onKeyPress(.return) {
                    guard let selection else { return .ignored }
                    open(selection)
                    return .handled
                }
            }
        }
        .onAppear { isFocused = true }
        .onChange(of: recent) { if let selection, !recent.contains(selection) { self.selection = nil } }
    }
}

private struct RecentPhoto: View {
    let url: URL
    let isSelected: Bool
    let missing: () -> Void

    @State private var picture: CGImage?
    @Environment(\.displayScale) private var scale

    var body: some View {
        VStack(spacing: 8) {
            Group {
                if let picture {
                    Image(decorative: picture, scale: scale).resizable().scaledToFit()
                } else {
                    Rectangle().fill(.quaternary).aspectRatio(4 / 3, contentMode: .fit)
                        .overlay { Image(systemName: "photo").font(.title).foregroundStyle(.secondary) }
                }
            }
            .padding(3)
            .overlay { if isSelected { Rectangle().strokeBorder(Color.accentColor, lineWidth: 3) } }
            .frame(height: 160, alignment: .bottom)
            Text(url.lastPathComponent).font(.callout).lineLimit(1).truncationMode(.middle)
        }
        .frame(maxWidth: .infinity)
        .contentShape(.rect)
        .help(url.lastPathComponent)
        .task(id: url) {
            let found = await RecentPhotos.look(for: url)
            if found.exists { picture = found.picture } else { missing() }
        }
    }
}
