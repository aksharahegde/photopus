import CoreGraphics
import Foundation
import ImageIO
import Synchronization
import Testing
@testable import Photopus

/// Phase 28: the AI provider settings and client. No test touches the network: `Stub` answers every request.
@Suite(.serialized)
struct AITests {
    // MARK: Provider

    @Test(arguments: [
        ("localhost", true), ("127.0.0.1", true), ("127.4.5.6", true), ("::1", true), ("[::1]", true),
        ("192.168.1.20", true), ("10.0.0.5", true), ("172.16.0.1", true), ("172.31.255.255", true), ("169.254.3.4", true),
        ("fd12:3456::1", true), ("fe80::1", true), ("mac-mini.local", true),
        ("172.32.0.1", false), ("8.8.8.8", false), ("api.openai.com", false), ("openrouter.ai", false), ("2001:db8::1", false), ("local.example.com", false),
    ])
    func localOrRemote(_ host: String, _ isLocal: Bool) {
        #expect(AIProvider.isLocal(host) == isLocal)
    }

    @Test func problems() {
        #expect(AIProvider().problem == nil, "Off is never a problem")
        #expect(AIProvider(kind: .custom, url: "", model: "m").problem != nil)
        #expect(AIProvider(kind: .custom, url: "not a url", model: "m").problem != nil)
        #expect(AIProvider(kind: .custom, url: "ftp://example.com/v1", model: "m").problem != nil)
        #expect(AIProvider(kind: .custom, url: "http://example.com/v1", model: "m").problem != nil, "plain http across the internet")
        #expect(AIProvider(kind: .custom, url: "http://192.168.1.5:11434/v1", model: "m").problem == nil, "plain http at home is fine")
        #expect(AIProvider(kind: .openAI, url: AIProvider.Kind.openAI.url, model: "").problem != nil, "no model")
        #expect(AIProvider(kind: .openAI, url: AIProvider.Kind.openAI.url, model: "gpt").problem == nil)
        #expect(AIProvider(kind: .openAI, url: AIProvider.Kind.openAI.url, model: "gpt").isRemote)
        #expect(!AIProvider(kind: .ollama, url: AIProvider.Kind.ollama.url, model: "m").isRemote)
        #expect(AIProvider(kind: .off, url: AIProvider.Kind.ollama.url, model: "m").endpoint == nil, "Off never calls anything")
    }

    @Test func presetsFillTheURLOnlyWhileUnedited() {
        #expect(AIProvider.url(switchingTo: .ollama, from: "") == AIProvider.Kind.ollama.url)
        #expect(AIProvider.url(switchingTo: .openAI, from: AIProvider.Kind.ollama.url) == AIProvider.Kind.openAI.url)
        #expect(AIProvider.url(switchingTo: .custom, from: AIProvider.Kind.openRouter.url) == "")
        #expect(AIProvider.url(switchingTo: .openAI, from: "http://my-box:8080/v1") == "http://my-box:8080/v1", "a URL the user typed stays")
    }

    // MARK: Client

    private static let provider = AIProvider(kind: .custom, url: "https://ai.test/v1", model: "vision-9b")

    private static func client(key: String? = nil, _ answer: @escaping @Sendable (URLRequest) -> (Int, String)) -> AIClient {
        Stub.answer.withLock { $0 = answer }
        Stub.requests.withLock { $0 = [] }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [Stub.self]
        return AIClient(provider: provider, key: key, session: URLSession(configuration: configuration))
    }

    private static func reply(_ content: String) -> String {
        let escaped = String(data: try! JSONSerialization.data(withJSONObject: [content], options: .fragmentsAllowed), encoding: .utf8)!.dropFirst().dropLast()
        return #"{"choices":[{"message":{"role":"assistant","content":\#(escaped)}}]}"#
    }

    @Test func requestIsOpenAIShaped() async throws {
        let client = Self.client { _ in (200, Self.reply(#"{"top":"blue","bottom":"green"}"#)) }
        _ = try await client.test()
        let request = try #require(Stub.requests.withLock { $0.first })
        #expect(request.url?.absoluteString == "https://ai.test/v1/chat/completions")
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil, "no key, no header")
        let body = try #require(try JSONSerialization.jsonObject(with: request.bodyData) as? [String: Any])
        #expect(body["model"] as? String == "vision-9b")
        #expect((body["response_format"] as? [String: String])?["type"] == "json_object")
        let content = try #require(((body["messages"] as? [[String: Any]])?.first?["content"]) as? [[String: Any]])
        #expect(content.map { $0["type"] as? String } == ["text", "image_url"])
        let image = try #require((content[1]["image_url"] as? [String: String])?["url"])
        #expect(image.hasPrefix("data:image/jpeg;base64,"))
    }

    @Test func keyIsSentAsBearer() async throws {
        let client = Self.client(key: "sk-test") { _ in (200, #"{"data":[]}"#) }
        _ = try await client.models()
        #expect(Stub.requests.withLock { $0.first?.value(forHTTPHeaderField: "Authorization") } == "Bearer sk-test")
    }

    @Test func modelsInBothShapes() async throws {
        #expect(try await Self.client { _ in (200, #"{"object":"list","data":[{"id":"b-model"},{"id":"a-model"}]}"#) }.models() == ["a-model", "b-model"])
        #expect(try await Self.client { _ in (200, #"{"models":[{"id":"only"}]}"#) }.models() == ["only"])
        #expect(Stub.requests.withLock { $0.first?.url?.absoluteString } == "https://ai.test/v1/models")
    }

    @Test(arguments: [
        #"{"a":1}"#,
        "```json\n{\"a\":1}\n```",
        "Sure! Here it is: {\"a\":1} Hope that helps.",
        "<think>maybe {\"b\":2}?</think>\n{\"a\":1}",
        #"{"a":1,"s":"a } inside"}"#,
    ])
    func findsTheJSON(_ text: String) throws {
        let data = try #require(AIClient.jsonObject(in: text))
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["a"] as? Int == 1)
    }

    @Test func noJSONIsNil() {
        #expect(AIClient.jsonObject(in: "no braces here") == nil)
        #expect(AIClient.jsonObject(in: "{not json}") == nil)
        #expect(AIClient.jsonObject(in: "[1, 2]") == nil)
    }

    @Test func retriesWithoutResponseFormat() async throws {
        let client = Self.client { request in
            let body = (try? JSONSerialization.jsonObject(with: request.bodyData) as? [String: Any]) ?? [:]
            return body["response_format"] == nil ? (200, Self.reply(#"{"top":"Blue","bottom":"dark green"}"#))
                : (400, #"{"error":{"message":"Unsupported parameter: response_format"}}"#)
        }
        _ = try await client.test()
        #expect(Stub.requests.withLock { $0.count } == 2)
    }

    @Test func retriesWithoutEachRefusedOption() async throws {
        let client = Self.client { request in
            let body = (try? JSONSerialization.jsonObject(with: request.bodyData) as? [String: Any]) ?? [:]
            if body["reasoning_effort"] != nil { return (400, #"{"error":{"message":"Unrecognized request argument supplied: reasoning_effort"}}"#) }
            if body["response_format"] != nil { return (400, #"{"error":{"message":"response_format is not supported"}}"#) }
            return (200, Self.reply(#"{"top":"blue","bottom":"green"}"#))
        }
        _ = try await client.test()
        #expect(Stub.requests.withLock { $0.count } == 3)
        let first = try JSONSerialization.jsonObject(with: #require(Stub.requests.withLock { $0.first }).bodyData) as? [String: Any]
        #expect(first?["reasoning_effort"] as? String == "none", "thinking off unless the provider refuses it")
    }

    @Test func otherBadRequestsAreNotRetried() async throws {
        let client = Self.client { _ in (400, #"{"error":{"message":"context too long"}}"#) }
        await #expect(throws: AIClient.Failure.server(400, "context too long")) { try await client.test() }
        #expect(Stub.requests.withLock { $0.count } == 1)
    }

    // MARK: Scan (Phase 29)

    @Test func readsAScanLeniently() throws {
        let answer = #"""
        {"parts": [{"name": "sky", "kind": "Sky", "box": [0, 0, 1000, 400], "confidence": 0.9},
                   {"label": "boat", "kind": "vessel", "bbox_2d": [600, 800, 200, 500]},
                   {"name": "speck", "kind": "water", "box": [10, 10, 11, 11]},
                   {"name": "broken", "box": [1, 2, 3]}],
         "has_sky": 1.4, "has_water": "0.2",
         "photo_kind": {"value": "Landscape", "confidence": 0.8}, "sky": "blue",
         "scenes": {"night": 0.1, "sunset": 0.7, "party": 0.9}, "extra": true}
        """#
        let scan = try #require(AIScan.read(Data(answer.utf8)))
        #expect(scan.parts.count == 2, "no speck, no broken box")
        #expect(scan.parts[0].kind == .sky && scan.parts[0].box == CGRect(x: 0, y: 0.6, width: 1, height: 0.4), "top 40% is y 0.6...1 with y up")
        #expect(scan.parts[1].name == "boat" && scan.parts[1].kind == .other && scan.parts[1].confidence == 0.5)
        #expect(abs(scan.parts[1].box.minX - 0.2) < 1e-9 && abs(scan.parts[1].box.maxY - 0.5) < 1e-9, "corners in either order")
        #expect(scan.sky == 1 && scan.water == 0.2)
        #expect(scan.photoKind == .init(value: .landscape, confidence: 0.8))
        #expect(scan.skyKind == .init(value: .blue, confidence: 0.5))
        #expect(scan.scenes == [.night: 0.1, .sunset: 0.7])
        #expect(AIScan.read(Data(#"{"answer": "a boat"}"#.utf8)) == nil, "nothing usable")
    }

    @Test(arguments: [
        (401, #"{"error":{"message":"Incorrect API key"}}"#, AIClient.Failure.keyRefused),
        (403, "", AIClient.Failure.keyRefused),
        (404, #"{"error":"model 'nope' not found"}"#, AIClient.Failure.notFound),
        (400, #"{"error":{"message":"this model does not support image input"}}"#, AIClient.Failure.noPictures),
        (500, #"{"error":"out of memory"}"#, AIClient.Failure.server(500, "out of memory")),
    ])
    func failuresInWords(_ code: Int, _ body: String, _ failure: AIClient.Failure) async {
        let client = Self.client { _ in (code, body) }
        await #expect(throws: failure) { try await client.test() }
    }

    @Test func wrongAnswerFailsTheTest() async {
        let client = Self.client { _ in (200, Self.reply(#"{"top":"red","bottom":"red"}"#)) }
        await #expect(throws: AIClient.Failure.notJSON) { try await client.test() }
        let prose = Self.client { _ in (200, Self.reply("The top is blue and the bottom is green.")) }
        await #expect(throws: AIClient.Failure.notJSON) { try await prose.test() }
    }

    @Test func cantConnect() async {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [Refused.self]
        let client = AIClient(provider: AIProvider(kind: .ollama, url: AIProvider.Kind.ollama.url, model: "m"), session: URLSession(configuration: configuration))
        await #expect(throws: AIClient.Failure.cantConnect("Is Ollama running?")) { try await client.models() }
    }

    @Test func picturesAreSmallAndPlain() throws {
        let big = CGContext(data: nil, width: 4000, height: 3000, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!.makeImage()!
        let data = try #require(AIClient.jpeg(big))
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        #expect(properties[kCGImagePropertyPixelWidth] as? Int == 1024)
        #expect(properties[kCGImagePropertyPixelHeight] as? Int == 768)
        #expect(properties[kCGImagePropertyGPSDictionary] == nil)
    }

    /// Opening, editing and exporting never calls a provider. Photopus has no other networking code.
    @Test func editingSendsNothing() throws {
        let before = AIClient.requestsSent.load(ordering: .relaxed)
        let photo = try Photo(url: Fixtures.hdr), url = Fixtures.folder.appending(path: "\(UUID().uuidString).jpg")
        var state = EditDocumentState(globalAdjustments: LayerAdjustment(contrast: 20, saturation: -30))
        state.localEdits = [LocalEdit(name: "Sky", mask: .sky, adjustments: LayerAdjustment(exposure: -0.5))]
        try Renderer.shared.write(photo, state, ExportSettings(format: .jpeg), to: url)
        #expect(AIClient.requestsSent.load(ordering: .relaxed) == before)
    }

    // MARK: Keychain

    @Test func keychainRoundTrip() {
        let service = "Photopus AI Tests", host = "test-\(UUID().uuidString).example"
        defer { Keychain.setKey("", for: host, service: service) }
        #expect(Keychain.key(for: host, service: service) == nil)
        #expect(Keychain.setKey("sk-one", for: host, service: service))
        #expect(Keychain.key(for: host, service: service) == "sk-one")
        #expect(Keychain.setKey("sk-two", for: host, service: service))
        #expect(Keychain.key(for: host, service: service) == "sk-two")
        #expect(Keychain.setKey("", for: host, service: service))
        #expect(Keychain.key(for: host, service: service) == nil)
    }
}

/// Answers requests with whatever the test set, and keeps them.
final class Stub: URLProtocol, @unchecked Sendable {
    static let answer = Mutex<@Sendable (URLRequest) -> (Int, String)>({ _ in (500, "") })
    static let requests = Mutex<[URLRequest]>([])

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        var kept = request
        kept.httpBody = request.bodyData
        Self.requests.withLock { $0.append(kept) }
        let (code, body) = Self.answer.withLock { $0 }(kept)
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

final class Refused: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() { client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost)) }
    override func stopLoading() {}
}

extension URLRequest {
    /// URLSession moves a body into a stream before a URLProtocol sees it.
    var bodyData: Data {
        if let httpBody { return httpBody }
        guard let stream = httpBodyStream else { return Data() }
        stream.open(); defer { stream.close() }
        var data = Data(), buffer = [UInt8](repeating: 0, count: 65536)
        while stream.hasBytesAvailable { let n = stream.read(&buffer, maxLength: buffer.count); if n <= 0 { break }; data.append(buffer, count: n) }
        return data
    }
}
