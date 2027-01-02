import Foundation

/// A one-click look, from docs/presets.md. Only slider values: choosing one changes the edits as if the sliders were moved.
struct Preset: Identifiable, Equatable, Sendable {
    enum Group: String, CaseIterable, Sendable { case vivid = "Vivid", dramatic = "Dramatic", cinematic = "Cinematic", film = "Film", mood = "Mood", mono = "Mono", mine = "Mine" }

    /// Also the name shown, and what an undo step remembers.
    let id: String
    let group: Group
    /// The tooltip.
    let help: String
    var adjustments = LayerAdjustment()
    var monochrome: Monochrome.Preset?
    /// Vignette strength, used only when the vignette is off.
    var vignette = 0.0
    /// Your own presets' names. Built-in ones show their id.
    var displayName: String?

    var name: String { displayName ?? id }
    /// Black & White has no strength, so a Mono preset is all or nothing.
    var hasAmount: Bool { monochrome == nil }

    static func named(_ name: String?) -> Preset? { shown.first { $0.id == name } }

    /// The built-in ones, then yours.
    static var shown: [Preset] { all + mine }

    /// Groups that have a preset, in order.
    static var groups: [Group] { let used = Set(shown.map(\.group)); return Group.allCases.filter(used.contains) }

    /// Adds to the sliders already set and limits each to its range. A wheel goes in only where the wheel is neutral.
    func apply(to state: EditDocumentState) -> EditDocumentState {
        var s = state, a = s.globalAdjustments
        for slider in LayerAdjustment.sliders { a[keyPath: slider] += adjustments[keyPath: slider] }
        for wheel in [\LayerAdjustment.shadowGrade, \.midtoneGrade, \.highlightGrade] where a[keyPath: wheel].isNeutral {
            a[keyPath: wheel] = adjustments[keyPath: wheel]
        }
        s.globalAdjustments = a
        if let monochrome {
            s.monochrome.choose(monochrome)
            s.monochrome.enabled = true
        }
        if vignette != 0, !s.vignette.enabled { (s.vignette.enabled, s.vignette.intensity) = (true, vignette) }
        return s.checked
    }
}

extension Preset {
    private static func grade(_ hue: Double, _ saturation: Double, _ luminance: Double = 0) -> ToneGrade {
        ToneGrade(hue: hue, saturation: saturation, luminance: luminance)
    }

    /// In the order the grid shows them.
    static let all: [Preset] = [
        Preset(id: "Vivid", group: .vivid, help: "Brighter colour and contrast",
               adjustments: LayerAdjustment(contrast: 15, highlights: -10, shadows: 10, saturation: 20, vibrance: 25, clarity: 5)),
        Preset(id: "Vivid Warm", group: .vivid, help: "Brighter colour and contrast, a little warmer",
               adjustments: LayerAdjustment(contrast: 15, highlights: -10, shadows: 10, temperature: 15, tint: 3, saturation: 18, vibrance: 25,
                                            highlightGrade: grade(0.11, 0.06), clarity: 5)),
        Preset(id: "Vivid Cool", group: .vivid, help: "Brighter colour and contrast, a little cooler",
               adjustments: LayerAdjustment(contrast: 15, highlights: -10, shadows: 10, temperature: -15, saturation: 18, vibrance: 25,
                                            shadowGrade: grade(0.60, 0.06), clarity: 5)),

        Preset(id: "Dramatic", group: .dramatic, help: "Deep shadows, held-back highlights and muted colour",
               adjustments: LayerAdjustment(contrast: 35, highlights: -40, shadows: -20, whites: 10, blacks: -15, saturation: -15, clarity: 25), vignette: -25),
        Preset(id: "Dramatic Warm", group: .dramatic, help: "Deep shadows and muted colour, a little warmer",
               adjustments: LayerAdjustment(contrast: 35, highlights: -40, shadows: -20, whites: 10, blacks: -15, temperature: 20, saturation: -12,
                                            midtoneGrade: grade(0.09, 0.10), clarity: 25), vignette: -25),
        Preset(id: "Dramatic Cool", group: .dramatic, help: "Deep shadows and muted colour, a little cooler",
               adjustments: LayerAdjustment(contrast: 35, highlights: -40, shadows: -20, whites: 10, blacks: -15, temperature: -20, saturation: -12,
                                            shadowGrade: grade(0.60, 0.14), clarity: 25), vignette: -25),

        Preset(id: "Teal & Orange", group: .cinematic, help: "Teal shadows and orange highlights, like a film still",
               adjustments: LayerAdjustment(contrast: 20, highlights: -15, blacks: -10, saturation: -10, vibrance: 15,
                                            shadowGrade: grade(0.53, 0.30), midtoneGrade: grade(0.07, 0.04), highlightGrade: grade(0.08, 0.25), clarity: 5), vignette: -10),
        Preset(id: "Cinematic Warm", group: .cinematic, help: "Golden light with soft, lifted blacks",
               adjustments: LayerAdjustment(contrast: 10, highlights: -25, shadows: 5, whites: -10, blacks: 8, temperature: 20, tint: 4, saturation: -10,
                                            shadowGrade: grade(0.08, 0.08, 5), highlightGrade: grade(0.11, 0.08)), vignette: -15),
        Preset(id: "Cinematic Cool", group: .cinematic, help: "Darker, with blue shadows and muted colour",
               adjustments: LayerAdjustment(exposure: -0.2, contrast: 15, highlights: -20, temperature: -25, tint: 5, saturation: -20,
                                            shadowGrade: grade(0.60, 0.28), highlightGrade: grade(0.50, 0.08), clarity: 10), vignette: -15),
        Preset(id: "Bleach Bypass", group: .cinematic, help: "Hard contrast, little colour and gritty detail",
               adjustments: LayerAdjustment(contrast: 50, highlights: -10, whites: 15, blacks: -20, saturation: -60, clarity: 40), vignette: -20),

        Preset(id: "Warm Film", group: .film, help: "Soft contrast, warm highlights and lifted blacks",
               adjustments: LayerAdjustment(contrast: -5, highlights: -20, shadows: 5, blacks: 15, temperature: 10, tint: 4, saturation: -5, vibrance: 10,
                                            shadowGrade: grade(0.50, 0.05), highlightGrade: grade(0.10, 0.08))),
        Preset(id: "Cool Film", group: .film, help: "Lifted blacks with a green-teal cast in the shadows",
               adjustments: LayerAdjustment(contrast: 5, highlights: -15, blacks: 12, temperature: -8, tint: -4, saturation: -10,
                                            shadowGrade: grade(0.45, 0.08), highlightGrade: grade(0.14, 0.04))),
        Preset(id: "Faded", group: .film, help: "A matte look: lifted blacks and dimmed whites",
               adjustments: LayerAdjustment(contrast: -20, whites: -15, blacks: 30, saturation: -15, shadowGrade: grade(0.60, 0.05, 8), clarity: -5)),
        Preset(id: "Vintage", group: .film, help: "Warm, washed out and darker at the corners, like an old print",
               adjustments: LayerAdjustment(contrast: -15, highlights: -10, whites: -20, blacks: 25, temperature: 18, saturation: -30,
                                            midtoneGrade: grade(0.10, 0.10)), vignette: -20),

        Preset(id: "Light & Airy", group: .mood, help: "Bright, open shadows and soft colour",
               adjustments: LayerAdjustment(exposure: 0.3, contrast: -15, highlights: -20, shadows: 30, whites: 10, temperature: 5, saturation: -10, vibrance: 5, clarity: -5)),
        Preset(id: "Moody", group: .mood, help: "Darker and muted, with cool shadows",
               adjustments: LayerAdjustment(exposure: -0.3, contrast: 15, highlights: -30, shadows: -15, blacks: 10, temperature: -5, saturation: -25,
                                            shadowGrade: grade(0.55, 0.08), clarity: 10), vignette: -25),

        Preset(id: "Mono", group: .mono, help: "Neutral black and white", monochrome: .clean),
        Preset(id: "Noir", group: .mono, help: "Black and white with strong contrast", monochrome: .noir),
        Preset(id: "Silver", group: .mono, help: "A bright, slightly cool silver print", monochrome: .silver),
        Preset(id: "Tonal", group: .mono, help: "Soft, low-contrast black and white", monochrome: .tonal),
        Preset(id: "Sepia", group: .mono, help: "Black and white with a warm brown tint", monochrome: .sepia),
    ]
}

// MARK: Your presets

/// Saved with Save as Preset…, from docs/phases/phase-41.md. `defaults` is for tests, which must never touch the real ones.
extension Preset {
    private struct Stored: Codable {
        var id: String, name: String, adjustments: LayerAdjustment, vignette: Double, monochrome: Monochrome.Preset?
    }

    static let mineKey = "presets.mine"

    /// Nil when what is saved can't be read, say from a newer version: then nothing may overwrite it.
    private static func stored(_ defaults: UserDefaults) -> [Stored]? {
        guard let data = defaults.data(forKey: mineKey) else { return [] }
        return try? JSONDecoder().decode([Stored].self, from: data)
    }

    private static func store(_ list: [Stored], _ defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(list) { defaults.set(data, forKey: mineKey) }
    }

    static func mine(in defaults: UserDefaults = .standard) -> [Preset] {
        (stored(defaults) ?? []).map {
            Preset(id: $0.id, group: .mine, help: "Your preset", adjustments: $0.adjustments, monochrome: $0.monochrome, vignette: $0.vignette, displayName: $0.name)
        }
    }

    static var mine: [Preset] { mine() }

    /// Keeps what a preset can hold: the whole-photo sliders and wheels, the vignette's strength and the Black & White style.
    @discardableResult static func save(_ name: String, from state: EditDocumentState, in defaults: UserDefaults = .standard) -> Preset? {
        guard var list = stored(defaults) else { return nil }
        let mono = state.monochrome.enabled && state.monochrome.shown != .custom ? state.monochrome.shown : nil
        let new = Stored(id: "mine.\(UUID().uuidString)", name: String(name.prefix(100)), adjustments: state.globalAdjustments,
                         vignette: state.vignette.enabled ? state.vignette.intensity : 0, monochrome: mono)
        list.append(new)
        store(list, defaults)
        return mine(in: defaults).first { $0.id == new.id }
    }

    static func delete(_ id: String, in defaults: UserDefaults = .standard) {
        guard var list = stored(defaults) else { return }
        list.removeAll { $0.id == id }
        store(list, defaults)
    }
}
