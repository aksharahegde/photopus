import SwiftUI

/// Photopus ▸ Settings. One pane for now: the AI provider, from docs/phases/phase-28.md.
struct SettingsView: View {
    var body: some View {
        TabView {
            Tab("AI", systemImage: "sparkles") { AISettingsView() }
        }
        .frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct AISettingsView: View {
    @AppStorage(AIProvider.kindKey) private var kind = AIProvider.Kind.off
    @AppStorage(AIProvider.urlKey) private var url = ""
    @AppStorage(AIProvider.modelKey) private var model = ""
    @State private var key = ""
    /// The host whose key `key` holds, so a key is never saved under the wrong host while the URL is being typed.
    @State private var keyHost: String?
    @State private var models: [String] = []
    @State private var test = TestState.idle

    private enum TestState: Equatable { case idle, running, passed(String), failed(String) }

    private var provider: AIProvider { AIProvider(kind: kind, url: url, model: model) }
    private var isLocalKind: Bool { kind == .ollama || kind == .lmStudio }

    var body: some View {
        Form {
            Section {
                Picker("Provider", selection: $kind) {
                    ForEach(AIProvider.Kind.allCases, id: \.self) { Text($0.name).tag($0) }
                }
                .onChange(of: kind) { _, new in url = AIProvider.url(switchingTo: new, from: url); test = .idle }
            } footer: {
                if kind == .off { Text("Connect a vision model to scan photos with AI. Without one, nothing leaves this Mac.").foregroundStyle(.secondary) }
            }
            if kind != .off {
                Section {
                    TextField("URL", text: $url, prompt: Text("https://example.com/v1"))
                        .textContentType(.URL).autocorrectionDisabled()
                    SecureField("API Key", text: $key, prompt: Text(isLocalKind ? "Not needed for \(kind.name)" : "Optional"))
                    LabeledContent("Model") {
                        HStack(spacing: 6) {
                            TextField("Model", text: $model, prompt: Text("Model name")).labelsHidden().autocorrectionDisabled()
                            Menu {
                                if models.isEmpty { Text("No models listed") }
                                ForEach(models, id: \.self) { name in Button(name) { model = name } }
                            } label: { Image(systemName: "chevron.up.chevron.down") }
                                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                                .accessibilityLabel("Models from the provider")
                            Button { Task { await loadModels() } } label: { Image(systemName: "arrow.clockwise") }
                                .buttonStyle(.borderless).help("Refresh the list of models").accessibilityLabel("Refresh models")
                        }
                    }
                } footer: {
                    if let problem = provider.problem { Text(problem).foregroundStyle(.secondary) }
                }
                Section {
                    HStack {
                        Button("Test") { Task { await runTest() } }.disabled(provider.problem != nil || test == .running)
                        switch test {
                        case .idle: EmptyView()
                        case .running: ProgressView().controlSize(.small).accessibilityLabel("Testing")
                        case .passed(let text): Label(text, systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                        case .failed(let text): Label(text, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                        }
                    }
                } footer: {
                    if provider.isRemote, let host = provider.host {
                        Label("Photos you scan are sent to \(host), at most 1024 pixels and without location or other details. Your edits stay on this Mac.",
                              systemImage: "exclamationmark.shield")
                            .foregroundStyle(.orange)
                    }
                }
            }
        }
        .formStyle(.grouped)
        // Reads the key for the current host, then saves edits to it after a pause in typing.
        .task(id: provider.host) {
            keyHost = nil
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled, let host = provider.host else { return }
            key = Keychain.key(for: host) ?? ""
            keyHost = host
        }
        .task(id: key) {
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled, let host = keyHost, host == provider.host, (Keychain.key(for: host) ?? "") != key else { return }
            Keychain.setKey(key, for: host)
        }
        .task(id: "\(kind.rawValue) \(url) \(keyHost ?? "")") {
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            await loadModels()
        }
    }

    private func client() -> AIClient { AIClient(provider: AIProvider(kind: kind, url: url, model: model.isEmpty ? "-" : model), key: key) }

    private func loadModels() async {
        guard kind != .off, AIProvider(kind: kind, url: url, model: "-").problem == nil else { models = []; return }
        models = (try? await client().models()) ?? []
    }

    private func runTest() async {
        test = .running
        do {
            let time = try await AIClient(provider: provider, key: key).test()
            let seconds = Double(time.components.seconds) + Double(time.components.attoseconds) / 1e18
            test = .passed("Works: \(model) read the test picture in \(seconds.formatted(.number.precision(.fractionLength(1)))) s")
        } catch is CancellationError {
            test = .idle
        } catch {
            test = .failed(error.localizedDescription)
        }
    }
}
