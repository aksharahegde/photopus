import Foundation
import Observation

/// What Auto has learned from how you change its edits, from docs/phases/phase-16.md: for each photo, how its facts
/// looked and how far your whole-photo sliders ended up from Auto's. A new photo gets the offset of the most similar ones.
struct Taste: Codable, Equatable, Sendable {
    struct Sample: Codable, Equatable, Sendable {
        /// The fingerprint of the photo, so its own edit is never copied back.
        var photo: String
        var features: [Double]
        var offset: LayerAdjustment
        /// The same for each of Auto's local edits you kept, by its mask's name. Nil in files from before Phase 21.
        var local: [String: LayerAdjustment]?
    }
    var samples: [Sample] = []

    static let most = 200, neighbours = 5
    /// How many agreeing photos it takes to go half the way. One photo moves a third of the way.
    static let doubt = 2.0
    /// The sliders Auto learns, with how far taste may move each one.
    /// Key paths are immutable; Swift 6 just doesn't know they are Sendable.
    nonisolated(unsafe) static let sliders: [(WritableKeyPath<LayerAdjustment, Double>, limit: Double)] = [
        (\.exposure, 0.5), (\.contrast, 15), (\.highlights, 15), (\.shadows, 15), (\.whites, 15), (\.blacks, 15),
        (\.temperature, 10), (\.tint, 10), (\.saturation, 15), (\.vibrance, 15), (\.clarity, 15), (\.noiseReduction, 15), (\.dehaze, 10),
    ]

    /// A different kind of photo, or a different scene (night, snow, food, a page), is 1 away by itself, which is too far to count. Within a kind, how bright it is counts most;
    /// the depth of the shadows and the mix of sky, water and land count half, because they say little about taste.
    static func features(_ f: AutoFacts) -> [Double] {
        let kinds: [AutoEdit.Kind] = [.portrait, .subject, .landscape, .other], kind = AutoEdit.kind(f)
        let scenes = AutoEdit.scenes(f), sceneFlags: [AutoEdit.Scene] = [.night, .snow, .food, .document]
        let values = kinds.map { $0 == kind ? 0.5.squareRoot() : 0 } + [f.middle / 2, f.dark / 8, f.bright / 2, f.sky / 2, f.water / 2, f.nature / 2, f.hasPerson ? 0.5 : 0]
            + sceneFlags.map { scenes.contains($0) ? 1 : 0 }
        return values.map { $0.isFinite ? min(max($0, -10), 10) : 0 }
    }

    /// Samples kept before the scene flags were added are shorter: their missing flags count as no scene.
    static func distance(_ a: [Double], _ b: [Double]) -> Double {
        let n = max(a.count, b.count), a = a + Array(repeating: 0, count: n - a.count), b = b + Array(repeating: 0, count: n - b.count)
        return zip(a, b).reduce(0) { $0 + ($1.0 - $1.1) * ($1.0 - $1.1) }.squareRoot()
    }

    /// The learned difference between `kept` and Auto's own sliders, only for the sliders Auto learns.
    /// A slider is yours when it was set before Auto. Temperature and Tint go together, as in `AutoEdit.white`.
    static func isFree(_ slider: WritableKeyPath<LayerAdjustment, Double>, before: LayerAdjustment) -> Bool {
        slider == \LayerAdjustment.temperature || slider == \LayerAdjustment.tint ? before.temperature == 0 && before.tint == 0 : before[keyPath: slider] == 0
    }

    /// What Auto saw and did on one photo, kept with its undo step, so `learn` can tell your change from Auto's.
    struct Base: Sendable {
        var facts: AutoFacts
        /// What Auto sets on a fresh photo, without taste.
        var auto: LayerAdjustment
        /// The sliders before Auto: those already set are yours and say nothing about taste.
        var before: LayerAdjustment
        /// The nudge Auto added, and the unshrunk mean it came from.
        var nudge: Estimate
        var generation: Int
        /// What Auto sets on a fresh photo in each local edit `key` names.
        var autoEdits: [String: LayerAdjustment] = [:]
    }

    struct Estimate: Sendable, Equatable {
        /// What Auto adds: shrunk while few photos agree, and limited.
        var nudge = LayerAdjustment()
        /// What the similar photos say, before shrinking.
        var mean = LayerAdjustment()
        /// The same for Auto's local edits, by `key`.
        var localNudge: [String: LayerAdjustment] = [:], localMean: [String: LayerAdjustment] = [:]
    }

    /// Auto's local edits that mean the same on every photo. A Face edit's place is the photo's own.
    /// Fixed names, not the titles shown, which may change.
    static func key(_ edit: LocalEdit) -> String? {
        guard edit.isAuto == true else { return nil }
        return switch edit.mask {
        case .subject: "subject"
        case .background: "background"
        case .sky: "sky"
        case .water: "water"
        case .land: "land"
        default: nil
        }
    }

    /// Auto's local edits as a fresh Auto makes them, by `key`.
    static func autoEdits(_ s: EditDocumentState) -> [String: LayerAdjustment] {
        Dictionary(s.localEdits.compactMap { e in key(e).map { ($0, e.adjustments) } }) { a, _ in a }
    }

    /// How far you moved each of Auto's local edits that is still Auto's and on. Opacity scales what it does, so it
    /// scales what is learned; a deleted, hidden (or faded to nothing) or reshaped edit (no longer Auto's) says nothing.
    /// Nil when there is nothing, to keep the file small.
    static func localOffsets(kept: [LocalEdit], base: Base) -> [String: LayerAdjustment]? {
        var offsets: [String: LayerAdjustment] = [:]
        for edit in kept where edit.isEnabled && edit.opacity >= 0.05 {
            // Only the first, as Auto only rewrites the first.
            guard let key = key(edit), offsets[key] == nil, let auto = base.autoEdits[key] else { continue }
            var o = LayerAdjustment()
            for (slider, _) in sliders {
                let nudge = base.nudge.localNudge[key]?[keyPath: slider] ?? 0, mean = base.nudge.localMean[key]?[keyPath: slider] ?? 0
                o[keyPath: slider] = edit.adjustments[keyPath: slider] * edit.opacity - auto[keyPath: slider] - nudge + mean
            }
            offsets[key] = o
        }
        return offsets.isEmpty ? nil : offsets
    }

    /// How far you ended up from Auto, on the sliders that were free before it. Keeping a nudge as it is
    /// counts as the photos' whole mean, not the shrunk nudge, so being happy with Auto doesn't make it forget your taste.
    static func offset(kept: LayerAdjustment, base: Base) -> LayerAdjustment {
        var o = LayerAdjustment()
        for (slider, _) in sliders where isFree(slider, before: base.before) {
            o[keyPath: slider] = kept[keyPath: slider] - base.auto[keyPath: slider] - base.nudge.nudge[keyPath: slider] + base.nudge.mean[keyPath: slider]
        }
        return o
    }

    func offset(for f: AutoFacts, photo: String) -> LayerAdjustment { estimate(for: f, photo: photo).nudge }

    /// A weighted mean of the nearest photos of the same kind, then shrunk while few agree, and limited.
    func estimate(for f: AutoFacts, photo: String) -> Estimate {
        let here = Self.features(f)
        let near = samples.filter { $0.photo != photo }.map { (sample: $0, distance: Self.distance($0.features, here)) }
            .filter { $0.distance < 1 }.sorted { $0.distance < $1.distance }.prefix(Self.neighbours)
        var e = Estimate()
        guard !near.isEmpty else { return e }
        let weights = near.map { 1 / (1 + $0.distance) }
        /// Shrunk by how many photos say something about it, so a local edit few photos had moves less.
        func average(_ offsets: [(LayerAdjustment, Double)]) -> (nudge: LayerAdjustment, mean: LayerAdjustment) {
            var r = (nudge: LayerAdjustment(), mean: LayerAdjustment())
            let total = offsets.reduce(0) { $0 + $1.1 }, n = Double(offsets.count), shrink = n / (n + Self.doubt)
            for (slider, limit) in Self.sliders {
                let mean = offsets.reduce(0) { $0 + $1.0[keyPath: slider] * $1.1 } / total
                guard mean.isFinite else { continue }
                let step = slider == \LayerAdjustment.exposure ? 100.0 : 10
                func limited(_ v: Double) -> Double { (min(max(v, -limit), limit) * step).rounded() / step }
                (r.mean[keyPath: slider], r.nudge[keyPath: slider]) = (limited(mean), limited(mean * shrink))
            }
            return r
        }
        (e.nudge, e.mean) = average(zip(near, weights).map { ($0.sample.offset, $1) })
        for key in Set(near.flatMap { $0.sample.local?.keys.map { $0 } ?? [] }) {
            let offsets = zip(near, weights).compactMap { n, w in n.sample.local?[key].map { ($0, w) } }
            (e.localNudge[key], e.localMean[key]) = average(offsets)
        }
        return e
    }

    /// One sample a photo: the latest edit is the one you meant.
    mutating func keep(_ sample: Sample) {
        samples.removeAll { $0.photo == sample.photo }
        samples.append(sample)
        if samples.count > Self.most { samples.removeFirst(samples.count - Self.most) }
    }

    mutating func forget(photo: String) { samples.removeAll { $0.photo == photo } }
}

extension Taste {
    /// The taste on disk, shared by every window. Without a file, as in tests, it lives only in memory.
    @MainActor @Observable final class Memory {
        static let shared = Memory(file: .applicationSupportDirectory.appending(path: "Photopus/Taste.json"), defaults: .standard)

        private(set) var taste: Taste
        /// Goes up when you forget, so an open photo's earlier Auto is not learned again.
        private(set) var generation = 0
        var isOn: Bool { didSet { defaults?.set(!isOn, forKey: Self.offKey) } }
        @ObservationIgnored private let file: URL?
        @ObservationIgnored private let defaults: UserDefaults?
        private static let offKey = "AutoDoesNotLearn"

        init(file: URL?, defaults: UserDefaults? = nil) {
            (self.file, self.defaults) = (file, defaults)
            isOn = !(defaults?.bool(forKey: Self.offKey) ?? false)
            // A damaged file is the same as no file: what was learned can be learned again.
            taste = file.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode(Taste.self, from: $0) } ?? Taste()
        }

        func keep(_ sample: Sample) {
            guard isOn else { return }
            let before = taste
            taste.keep(sample)
            if taste != before { write() }
        }

        func forget(photo: String) {
            guard taste.samples.contains(where: { $0.photo == photo }) else { return }
            taste.forget(photo: photo)
            write()
        }

        func forgetAll() {
            (taste, generation) = (Taste(), generation + 1)
            if let file { try? FileManager.default.removeItem(at: file) }
        }

        func estimate(for f: AutoFacts, photo: String) -> Estimate { isOn ? taste.estimate(for: f, photo: photo) : Estimate() }

        private func write() {
            guard let file, let data = try? JSONEncoder().encode(taste) else { return }
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: file, options: .atomic)
        }
    }
}
