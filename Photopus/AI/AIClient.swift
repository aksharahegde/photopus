import CoreGraphics
import Foundation
import ImageIO
import Synchronization
import UniformTypeIdentifiers

/// Talks to an OpenAI-compatible provider: `/models` and `/chat/completions` with one picture. The only networking code
/// in Photopus, and used only when the user set a provider. See docs/phases/phase-28.md.
struct AIClient: Sendable {
    var provider: AIProvider
    var key: String?
    var session: URLSession = .shared
    var timeout: Duration = .seconds(120)

    /// Every request this process has sent. Tests check it stays 0 while the provider is Off.
    static let requestsSent = Atomic<Int>(0)

    enum Failure: LocalizedError, Equatable {
        case unusable(String), cantConnect(String), keyRefused, notFound, noPictures, notJSON, tooSlow, server(Int, String)

        var errorDescription: String? {
            switch self {
            case .unusable(let why): why
            case .cantConnect(let hint): "Can't reach the provider. \(hint)"
            case .keyRefused: "The provider refused the API key."
            case .notFound: "The provider doesn't know this URL or model. Check both."
            case .noPictures: "This model can't read pictures. Choose a vision model."
            case .notJSON: "The model's answer wasn't the JSON Photopus asked for."
            case .tooSlow: "The provider took too long to answer."
            case .server(let code, let message): message.isEmpty ? "The provider answered with error \(code)." : "The provider said: \(message)"
            }
        }
    }

    // MARK: Requests

    /// The models the provider offers. Empty when it lists none.
    func models() async throws -> [String] {
        let data = try await send(request("models", body: nil))
        struct List: Decodable { struct Model: Decodable { var id: String }; var data: [Model]? ; var models: [Model]? }
        guard let list = try? JSONDecoder().decode(List.self, from: data) else { throw Failure.notJSON }
        return (list.data ?? list.models ?? []).map(\.id).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// Asks about one picture, and returns the JSON object in the answer.
    func ask(_ prompt: String, about image: CGImage) async throws -> Data {
        guard let jpeg = Self.jpeg(image) else { throw Failure.unusable("Photopus couldn't prepare the picture.") }
        var body: [String: Any] = [
            "model": provider.model.trimmingCharacters(in: .whitespaces),
            "temperature": 0,
            "messages": [["role": "user", "content": [
                ["type": "text", "text": prompt],
                ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64," + jpeg.base64EncodedString()]],
            ]]],
            "response_format": ["type": "json_object"],
            // Thinking made a local model 3 to 5 times slower, for the same answers. See docs/phases/phase-29.md.
            "reasoning_effort": "none",
        ]
        var data: Data
        while true {
            do {
                data = try await send(request("chat/completions", body: body))
                break
            } catch Failure.server(400, let message) {
                // Not every provider takes these. The prompt asks for JSON anyway.
                guard let refused = ["reasoning_effort", "response_format"].first(where: { body[$0] != nil && message.localizedCaseInsensitiveContains($0) })
                        ?? (body["reasoning_effort"] != nil && message.localizedCaseInsensitiveContains("reasoning") ? "reasoning_effort" : nil) else {
                    throw Failure.server(400, message)
                }
                body[refused] = nil
            }
        }
        struct Reply: Decodable { struct Choice: Decodable { struct Message: Decodable { var content: String? }; var message: Message }; var choices: [Choice] }
        guard let text = (try? JSONDecoder().decode(Reply.self, from: data))?.choices.first?.message.content, let object = Self.jsonObject(in: text) else { throw Failure.notJSON }
        return object
    }

    /// One small made-up picture, blue over green, to check the URL, key, model, pictures and JSON all work.
    func test() async throws -> Duration {
        struct Answer: Decodable { var top: String; var bottom: String }
        var answer: Answer?
        let time = try await ContinuousClock().measure {
            let data = try await ask(#"Reply only with JSON: {"top": "<the colour of the top half>", "bottom": "<the colour of the bottom half>"}"#, about: Self.testPicture)
            answer = try? JSONDecoder().decode(Answer.self, from: data)
        }
        guard let answer, answer.top.localizedCaseInsensitiveContains("blue"), answer.bottom.localizedCaseInsensitiveContains("green") else { throw Failure.notJSON }
        return time
    }

    // MARK: Plumbing

    private func request(_ path: String, body: [String: Any]?) throws -> URLRequest {
        guard let base = provider.endpoint else { throw Failure.unusable(provider.problem ?? "Choose a provider in Settings.") }
        var request = URLRequest(url: base.appending(path: path), timeoutInterval: Double(timeout.components.seconds))
        if let key, !key.isEmpty { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        return request
    }

    private func send(_ request: URLRequest) async throws -> Data {
        Self.requestsSent.add(1, ordering: .relaxed)
        let data: Data, response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError {
            switch error.code {
            case .timedOut: throw Failure.tooSlow
            case .appTransportSecurityRequiresSecureConnection: throw Failure.unusable("A provider outside this Mac and its network needs a URL starting with https://.")
            case .cancelled: throw CancellationError()
            default:
                let local = provider.kind == .ollama ? "Is Ollama running?" : provider.kind == .lmStudio ? "Is LM Studio's server running?" : "Check the URL and your connection."
                throw Failure.cantConnect(local)
            }
        }
        guard let http = response as? HTTPURLResponse else { throw Failure.server(0, "") }
        guard (200..<300).contains(http.statusCode) else {
            let message = Self.message(in: data)
            switch http.statusCode {
            case 401, 403: throw Failure.keyRefused
            case 404 where !message.localizedCaseInsensitiveContains("image"): throw Failure.notFound
            default:
                if ["image", "vision", "multimodal"].contains(where: { message.localizedCaseInsensitiveContains($0) }) && !message.localizedCaseInsensitiveContains("response_format") { throw Failure.noPictures }
                throw Failure.server(http.statusCode, message)
            }
        }
        return data
    }

    /// The error text in an OpenAI-style or Ollama-style error body, or the body itself when short.
    static func message(in data: Data) -> String {
        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let error = object["error"] as? [String: Any], let message = error["message"] as? String { return message }
            if let message = object["error"] as? String { return message }
            if let message = object["message"] as? String { return message }
        }
        let text = String(decoding: data.prefix(300), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.contains("<") ? "" : text
    }

    /// The first JSON object in a model's answer: bare, in a ``` fence, after a <think> block, or with words around it.
    static func jsonObject(in text: String) -> Data? {
        var text = text
        if let end = text.range(of: "</think>") { text = String(text[end.upperBound...]) }
        guard let start = text.firstIndex(of: "{") else { return nil }
        var depth = 0, inString = false, escaped = false
        for i in text[start...].indices {
            let c = text[i]
            if inString {
                if escaped { escaped = false } else if c == "\\" { escaped = true } else if c == "\"" { inString = false }
            } else if c == "\"" { inString = true } else if c == "{" { depth += 1 } else if c == "}" {
                depth -= 1
                if depth == 0 {
                    let data = Data(text[start...i].utf8)
                    return (try? JSONSerialization.jsonObject(with: data)) is [String: Any] ? data : nil
                }
            }
        }
        return nil
    }

    /// JPEG at most 1024 px on the long edge, with no metadata.
    static func jpeg(_ image: CGImage, longEdge: Int = 1024) -> Data? {
        var image = image
        let long = max(image.width, image.height)
        if long > longEdge {
            let scale = Double(longEdge) / Double(long), w = max(1, Int(Double(image.width) * scale)), h = max(1, Int(Double(image.height) * scale))
            guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            guard let small = context.makeImage() else { return nil }
            image = small
        }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    static let testPicture: CGImage = {
        let context = CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(red: 0.1, green: 0.7, blue: 0.2, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 64, height: 32))
        context.setFillColor(red: 0.1, green: 0.3, blue: 0.9, alpha: 1)
        context.fill(CGRect(x: 0, y: 32, width: 64, height: 32))
        return context.makeImage()!
    }()
}
