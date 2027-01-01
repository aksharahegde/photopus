import SwiftUI

/// Image ▸ Describe an Edit: a field over the photo. Return applies and closes it, Esc closes it. See docs/phases/phase-31.md.
struct DescribeField: View {
    let editor: Editor
    @State private var text = ""
    @FocusState private var isFocused: Bool
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let reason = DescribedEdit.unavailable {
                Label(reason, systemImage: "apple.intelligence").foregroundStyle(.secondary)
            } else {
                HStack {
                    Image(systemName: "apple.intelligence").foregroundStyle(.secondary).accessibilityHidden(true)
                    TextField("Describe an edit", text: $text, prompt: Text("Make the sky bluer and the trees greener"))
                        .textFieldStyle(.plain)
                        .focused($isFocused)
                        .onSubmit(submit)
                    if editor.isDescribing { ProgressView().controlSize(.small).accessibilityLabel("Working") }
                }
                Text("On this Mac, with Apple Intelligence. Only your words are used.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(width: 420, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .glassEffect(.regular, in: .rect(cornerRadius: 14))
        .overlay { if contrast == .increased { RoundedRectangle(cornerRadius: 14).strokeBorder(.primary, lineWidth: 1) } }
        .padding(.top, 12)
        .onAppear { isFocused = true }
        .onChange(of: editor.describeFocus) { isFocused = true }
        // Clicking the photo or a slider takes the focus, and with it Esc: so the field closes, as a popover would.
        .onChange(of: isFocused) { if !isFocused && !editor.isDescribing { editor.showsDescribe = false } }
        .onExitCommand { editor.showsDescribe = false }
        .onChange(of: editor.isDescribing) { if !editor.isDescribing { editor.showsDescribe = false } }
        .onChange(of: editor.canDescribe) { if !editor.canDescribe && !editor.isDescribing { editor.showsDescribe = false } }
    }

    private func submit() {
        guard !editor.isDescribing else { return }
        let request = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !request.isEmpty else { return editor.showsDescribe = false }
        editor.describe(request)
    }
}
