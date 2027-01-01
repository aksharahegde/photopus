import Foundation

/// An OpenAI-compatible vision model the user connected in Settings. Off unless they chose one. See docs/phases/phase-28.md.
struct AIProvider: Equatable, Sendable {
    enum Kind: String, CaseIterable, Sendable {
        case off, ollama, lmStudio, openAI, openRouter, custom

        var name: String {
            switch self {
            case .off: "Off"
            case .ollama: "Ollama"
            case .lmStudio: "LM Studio"
            case .openAI: "OpenAI"
            case .openRouter: "OpenRouter"
            case .custom: "Custom"
            }
        }

        /// The URL a preset fills in. Empty for Off and Custom.
        var url: String {
            switch self {
            case .ollama: "http://localhost:11434/v1"
            case .lmStudio: "http://localhost:1234/v1"
            case .openAI: "https://api.openai.com/v1"
            case .openRouter: "https://openrouter.ai/api/v1"
            case .off, .custom: ""
            }
        }
    }

    var kind = Kind.off
    var url = ""
    var model = ""

    /// The URL to use after switching to `kind`. A URL the user typed stays; one a preset filled in follows the new preset.
    static func url(switchingTo kind: Kind, from url: String) -> String {
        let trimmed = url.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty || Kind.allCases.contains(where: { $0.url == trimmed }) ? kind.url : url
    }

    /// Nil unless it is a URL Photopus can call.
    var endpoint: URL? {
        guard kind != .off, problem == nil else { return nil }
        return URL(string: url.trimmingCharacters(in: .whitespaces))
    }

    var host: String? { URL(string: url.trimmingCharacters(in: .whitespaces))?.host(percentEncoded: false)?.lowercased() }

    var isRemote: Bool { host.map { !Self.isLocal($0) } ?? false }

    /// What is wrong with the settings, in words. Nil when they can be used.
    var problem: String? {
        guard kind != .off else { return nil }
        let text = url.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return "Enter the provider's URL." }
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme), let host, !host.isEmpty else {
            return "The URL should look like https://example.com/v1."
        }
        // A key or a photo in plain text across the internet. App Transport Security refuses it too.
        if scheme == "http", !Self.isLocal(host) { return "A provider outside this Mac and its network needs a URL starting with https://." }
        if model.trimmingCharacters(in: .whitespaces).isEmpty { return "Choose a model." }
        return nil
    }

    /// This Mac, its network, or a `.local` name. Anything else, a photo would leave home to reach.
    static func isLocal(_ host: String) -> Bool {
        let host = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if host == "localhost" || host.hasSuffix(".local") || host.hasSuffix(".localhost") { return true }
        var v4 = in_addr(), v6 = in6_addr()
        if inet_pton(AF_INET, host, &v4) == 1 {
            let b = withUnsafeBytes(of: &v4) { Array($0) }
            return b[0] == 127 || b[0] == 10 || (b[0] == 172 && (16...31).contains(b[1])) || (b[0] == 192 && b[1] == 168) || (b[0] == 169 && b[1] == 254)
        }
        if inet_pton(AF_INET6, host, &v6) == 1 {
            let b = withUnsafeBytes(of: &v6) { Array($0) }
            let isLoopback = b[0..<15].allSatisfy { $0 == 0 } && b[15] == 1
            return isLoopback || (b[0] & 0xfe) == 0xfc || (b[0] == 0xfe && (b[1] & 0xc0) == 0x80)
        }
        return false
    }
}

extension AIProvider {
    static let kindKey = "ai.provider", urlKey = "ai.url", modelKey = "ai.model"

    /// What Settings saved. The API key is in the Keychain, under the URL's host.
    static var saved: AIProvider {
        let d = UserDefaults.standard
        return AIProvider(kind: Kind(rawValue: d.string(forKey: kindKey) ?? "") ?? .off, url: d.string(forKey: urlKey) ?? "", model: d.string(forKey: modelKey) ?? "")
    }
}
