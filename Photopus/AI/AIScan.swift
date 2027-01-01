import CoreGraphics
import Foundation

/// What a vision model said about one photo when the user chose Scan with AI. See docs/phases/phase-29.md.
struct AIScan: Codable, Equatable, Sendable {
    enum PartKind: String, Codable, CaseIterable, Sendable { case sky, water, plants, ground, buildings, people, other }

    struct Part: Codable, Equatable, Sendable {
        var name: String
        var kind: PartKind
        /// A fraction of the uncropped photo, with y up.
        var box: CGRect
        var confidence: Double
    }

    /// A word the model chose, and how sure it was.
    struct Guess<Value: Codable & Equatable & Sendable>: Codable, Equatable, Sendable {
        var value: Value
        var confidence: Double
    }

    enum PhotoKind: String, Codable, CaseIterable, Sendable { case portrait, subject, landscape, other }
    enum SkyKind: String, Codable, CaseIterable, Sendable { case blue, cloud, sunset, night, none }
    enum Scene: String, Codable, CaseIterable, Sendable { case night, snow, food, sunset, document }

    var parts: [Part] = []
    /// How sure the model is that any sky, or any water, shows. Nil when it didn't say.
    var sky: Double?
    var water: Double?
    var photoKind: Guess<PhotoKind>?
    var skyKind: Guess<SkyKind>?
    var scenes: [Scene: Double] = [:]

    static let prompt = """
    Look at this photo and reply ONLY with one JSON object, no other words:
    {
      "parts": [{"name": "<a word or two>", "kind": "<sky|water|plants|ground|buildings|people|other>", "box": [x1, y1, x2, y2], "confidence": <0 to 1>}],
      "has_sky": <0 to 1>,
      "has_water": <0 to 1>,
      "photo_kind": {"value": "<portrait|subject|landscape|other>", "confidence": <0 to 1>},
      "sky": {"value": "<blue|cloud|sunset|night|none>", "confidence": <0 to 1>},
      "scenes": {"night": <0 to 1>, "snow": <0 to 1>, "food": <0 to 1>, "sunset": <0 to 1>, "document": <0 to 1>}
    }
    parts: every distinct region you can see, largest first, at most 12. Give each separate patch of sky or water its own part. \
    box: its bounding box, on a 0 to 1000 scale of the photo's width (x) and height (y), from the top left corner.
    has_sky: how sure you are that open sky shows directly anywhere in the photo, even a thin strip. Not specks of light between \
    leaves, and not a picture of the sky on a wall.
    has_water: how sure you are that a sea, lake, river, canal or pool shows. A drink, a glass or a bottle is not water: call it other.
    photo_kind: portrait = one or more people are the subject. subject = one clear subject that isn't a person, close enough to \
    fill a good part of the photo, such as a flower, a dish or a boat close up. landscape = a view of a place: sky, water, land, \
    streets or buildings, even with a small boat or person in it. other = anything else, such as a room or a page.
    sky: the sky's look. none when no sky shows.
    scenes: how sure you are the photo is taken at night, shows snow, shows food as its subject (not just a drink), shows a sunset or sunrise, \
    or is a document, page or screen.
    """

    /// Reads a model's answer. Missing fields stay unknown, and words and boxes Photopus doesn't know are dropped. Nil when nothing was usable.
    static func read(_ data: Data) -> AIScan? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        func unit(_ any: Any?) -> Double? {
            let n = (any as? NSNumber)?.doubleValue ?? (any as? String).flatMap(Double.init) ?? (any as? Bool).map { $0 ? 1 : 0 }
            return n.flatMap { $0.isFinite ? min(max($0, 0), 1) : nil }
        }
        func guess<V: RawRepresentable<String> & Codable & Equatable & Sendable>(_ any: Any?) -> Guess<V>? {
            let object = any as? [String: Any], word = (object?["value"] ?? any) as? String
            guard let value = word.flatMap({ V(rawValue: $0.lowercased().trimmingCharacters(in: .whitespaces)) }) else { return nil }
            return Guess(value: value, confidence: unit(object?["confidence"]) ?? 0.5)
        }
        var scan = AIScan()
        for case let part as [String: Any] in json["parts"] as? [Any] ?? [] {
            guard let box = box(part["box"] ?? part["bbox_2d"] ?? part["bbox"]) else { continue }
            let kind = (part["kind"] as? String).flatMap { PartKind(rawValue: $0.lowercased()) } ?? .other
            let name = (part["name"] ?? part["label"]) as? String ?? kind.rawValue
            scan.parts.append(Part(name: name, kind: kind, box: box, confidence: unit(part["confidence"]) ?? 0.5))
        }
        scan.sky = unit(json["has_sky"])
        scan.water = unit(json["has_water"])
        scan.photoKind = guess(json["photo_kind"])
        scan.skyKind = guess(json["sky"])
        for (key, value) in json["scenes"] as? [String: Any] ?? [:] {
            if let scene = Scene(rawValue: key.lowercased()), let p = unit(value) { scan.scenes[scene] = p }
        }
        return scan == AIScan() ? nil : scan
    }

    /// [x1, y1, x2, y2] on a 0...1000 scale from the top left, as a fraction with y up. Nil unless it has some size.
    static func box(_ any: Any?) -> CGRect? {
        guard let n = (any as? [Any])?.compactMap({ ($0 as? NSNumber)?.doubleValue }), n.count == 4, n.allSatisfy(\.isFinite) else { return nil }
        let c = n.map { min(max($0 / 1000, 0), 1) }
        let (x1, x2, y1, y2) = (min(c[0], c[2]), max(c[0], c[2]), min(c[1], c[3]), max(c[1], c[3]))
        guard x2 - x1 > 0.005, y2 - y1 > 0.005 else { return nil }
        return CGRect(x: x1, y: 1 - y2, width: x2 - x1, height: y2 - y1)
    }
}
