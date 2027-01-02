import SwiftUI

/// Help ▸ Keyboard Shortcuts. The same keys as docs/design.md §12; see docs/phases/phase-35.md.
struct ShortcutsView: View {
    static let windowID = "shortcuts"
    static let groups: [(String, [(String, String)])] = [
        ("Tools", [("Adjust", "A"), ("Effects", "E"), ("Crop", "C"), ("Describe an Edit", "⌘K"), ("Add a Brush Edit", "B")]),
        ("Edits", [("Undo / Redo", "⌘Z / ⇧⌘Z"), ("History", "⌥⌘Z"), ("Duplicate Edit", "⌘D"), ("Delete Edit", "Delete"), ("Move Edit Up / Down", "⌥⌘↑ / ⌥⌘↓"),
                   ("Copy / Paste Edits", "⇧⌘C / ⇧⌘V"), ("Reset a Slider", "Double-click")]),
        ("Viewing", [("Show Original", "Hold M"), ("Before & After", "Y"), ("Show Mask", "O"), ("Show HDR Overlay", "H"), ("Show Clipping", "J"),
                     ("Zoom In / Out", "⌘+ / ⌘−"), ("Actual Size", "⌘0"), ("Zoom to Fit", "⌘9"), ("Fit or 100%", "Z or double-click")]),
        ("Canvas", [("Move the Photo", "Drag, or hold Space with a brush"), ("Brush Size", "[ and ]"), ("Erase", "Hold ⌥ while painting"),
                    ("Finish / Cancel Crop", "Return / Esc"), ("Keep Shape in Freeform Crop", "Hold ⇧")]),
        ("File", [("Open", "⌘O"), ("Previous / Next Photo in Folder", "⌘[ / ⌘]"), ("Export", "⇧⌘E"), ("Keyboard Shortcuts", "⌘/")]),
    ]

    var body: some View {
        Form {
            ForEach(Self.groups, id: \.0) { group, rows in
                Section(group) {
                    ForEach(rows, id: \.0) { name, keys in
                        LabeledContent(name) { Text(keys).monospaced().foregroundStyle(.secondary) }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
        .preferredColorScheme(.dark)
    }
}
