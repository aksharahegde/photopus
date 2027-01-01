import Foundation
import FoundationModels

/// Words to edits. Apple's on-device model only picks from lists (a part, a look, an amount), and Photopus turns each
/// pick into slider values, so a wrong sign can't come from the model. Only the words go to it, never the photo.
/// See docs/phases/phase-31.md.
enum DescribedEdit {
    @Generable enum Part: String, CaseIterable, Sendable { case whole, subject, background, sky, water, plants, buildings, ground }

    @Generable enum Look: String, CaseIterable, Sendable {
        case brighter, darker, moreContrast, lessContrast, warmer, cooler, moreMagenta, moreGreen, moreColour, lessColour,
             liftShadows, deepenShadows, recoverHighlights, brighterHighlights, blackAndWhite, sharper, softer, lessHaze, moreHaze
    }

    @Generable enum Amount: String, CaseIterable, Sendable { case aBit, some, aLot }

    @Generable struct Move: Equatable, Sendable {
        @Guide(description: "The part of the photo the request names, or whole") var part: Part
        @Guide(description: "The change, in the request's own words") var look: Look
        var amount: Amount
    }

    @Generable struct Plan: Sendable {
        @Guide(description: "Only the changes the request asks for", .maximumCount(8)) var moves: [Move]
    }

    static let instructions = """
    You turn a photographer's request into changes for a photo editor. List only what the request asks for, nothing more.
    The part is whole unless the request names a part: subject for the main person or thing, background for everything behind it. \
    Trees, grass, leaves and flowers are plants. Houses, walls and roofs are buildings. Sand, rock, roads and the floor are ground.
    Each thing the request asks for is its own change: "warmer and brighter" is two changes.
    moreGreen and moreMagenta only fix a colour cast: a photo that looks too magenta needs moreGreen, one that looks too green needs moreMagenta. \
    Greener or lusher plants means moreColour, never moreGreen.
    Too yellow or too warm means cooler. Bluer means cooler. Sunset or golden means warmer, for the whole photo.
    Tone down means less colour. A house, a wall or a roof in the request means the buildings part.
    Pop means two changes: more colour and more contrast. Bring back the clouds means recover highlights. Moody means darker and more contrast.
    Dull, faded or muted means less colour. Too dark means brighter. Too bright means darker. Crisp or detailed means sharper.
    "A bit", "slightly" or "a touch" is aBit. "A lot", "much" or "very" is aLot. Otherwise some.
    """

    static func ask(_ request: String) async throws -> [Move] {
        let session = LanguageModelSession(instructions: instructions)
        return try await session.respond(to: request, generating: Plan.self, options: GenerationOptions(samplingMode: .greedy)).content.moves
    }

    /// Why it can't be used now, in words. Nil when it can.
    static var unavailable: String? { reason(SystemLanguageModel.default.availability) }

    static func reason(_ availability: SystemLanguageModel.Availability) -> String? {
        switch availability {
        case .available: nil
        case .unavailable(.appleIntelligenceNotEnabled): "Turn on Apple Intelligence in System Settings to describe edits."
        case .unavailable(.deviceNotEligible): "This Mac can't run Apple Intelligence."
        case .unavailable(.modelNotReady): "Apple Intelligence is still downloading."
        case .unavailable: "Apple Intelligence isn't available."
        }
    }

    // MARK: Words to sliders

    struct Result: Equatable {
        var state: EditDocumentState
        /// The last new edit, so its sliders show. Nil for Global.
        var selection: UUID?
        var note: String
    }

    /// `has` says whether the photo has a part, once it has been looked for.
    static func apply(_ moves: [Move], to state: EditDocumentState, has: (Mask) -> Bool) -> Result {
        var s = state, selection: UUID?, notes: [String] = []
        // Moves for one part join into one edit, in the order the request named them.
        let parts = moves.map(\.part).reduce(into: [Part]()) { if !$0.contains($1) { $0.append($1) } }
        for part in parts {
            let own = moves.filter { $0.part == part }
            if let mask = part.mask, !has(mask) {
                notes.append("No \(mask.title.lowercased()) found.")
                continue
            }
            var a = LayerAdjustment()
            for move in own {
                if move.look == .blackAndWhite && part == .whole {
                    if !s.monochrome.enabled { s.monochrome.choose(.clean) }
                    s.monochrome.enabled = true
                } else {
                    // Black and white on a part is less colour, a lot.
                    add(move.look, times: move.look == .blackAndWhite ? 2 : move.amount.times, to: &a, isWhole: part == .whole)
                }
            }
            if let mask = part.mask {
                let edit = LocalEdit(name: s.freeName(mask.title), mask: mask, adjustments: a)
                s.localEdits.append(edit)
                selection = edit.id
            } else {
                s.globalAdjustments = s.globalAdjustments.adding(a)
            }
            notes.append("\(part.mask?.title ?? "Photo"): \(own.map(\.look.words).joined(separator: ", ")).")
        }
        return Result(state: s.checked, selection: selection, note: notes.joined(separator: " "))
    }

    static func add(_ look: Look, times k: Double, to a: inout LayerAdjustment, isWhole: Bool) {
        switch look {
        case .brighter: a.exposure += 0.3 * k
        case .darker: a.exposure -= 0.3 * k
        case .moreContrast: a.contrast += 15 * k
        case .lessContrast: a.contrast -= 15 * k
        case .warmer: a.temperature += 12 * k
        case .cooler: a.temperature -= 12 * k
        case .moreMagenta: a.tint += 8 * k
        case .moreGreen: a.tint -= 8 * k
        case .moreColour: (a.vibrance, a.saturation) = (a.vibrance + 15 * k, a.saturation + 8 * k)
        case .lessColour, .blackAndWhite: (a.vibrance, a.saturation) = (a.vibrance - 15 * k, a.saturation - 8 * k)
        case .liftShadows: a.shadows += 20 * k
        case .deepenShadows: a.shadows -= 20 * k
        case .recoverHighlights: a.highlights -= 20 * k
        case .brighterHighlights: a.highlights += 20 * k
        case .sharper:
            a.clarity += 12 * k
            if isWhole { a.sharpening += 20 * k }
        case .softer: a.clarity -= 12 * k
        case .lessHaze: a.dehaze += 15 * k
        case .moreHaze: a.dehaze -= 15 * k
        }
    }
}

extension DescribedEdit.Part {
    /// Nil for the whole photo.
    var mask: Mask? {
        switch self {
        case .whole: nil
        case .subject: .subject
        case .background: .background
        case .sky: .sky
        case .water: .water
        case .plants: .plants
        case .buildings: .buildings
        case .ground: .ground
        }
    }
}

extension DescribedEdit.Amount {
    var times: Double {
        switch self {
        case .aBit: 0.5
        case .some: 1
        case .aLot: 2
        }
    }
}

extension DescribedEdit.Look {
    /// For the note.
    var words: String {
        switch self {
        case .moreContrast: "more contrast"
        case .lessContrast: "less contrast"
        case .moreMagenta: "more magenta"
        case .moreGreen: "more green"
        case .moreColour: "more colour"
        case .lessColour: "less colour"
        case .liftShadows: "shadows lifted"
        case .deepenShadows: "shadows deepened"
        case .recoverHighlights: "highlights recovered"
        case .brighterHighlights: "brighter highlights"
        case .blackAndWhite: "black and white"
        case .lessHaze: "less haze"
        case .moreHaze: "more haze"
        default: rawValue
        }
    }
}

extension LayerAdjustment {
    /// Every slider of both added. Tone grades stay as they are: no look changes them.
    func adding(_ other: LayerAdjustment) -> LayerAdjustment {
        var a = self
        for slider in [\LayerAdjustment.exposure, \.contrast, \.highlights, \.shadows, \.whites, \.blacks, \.temperature, \.tint, \.saturation, \.vibrance,
                       \.clarity, \.sharpening, \.noiseReduction, \.dehaze] {
            a[keyPath: slider] += other[keyPath: slider]
        }
        return a
    }
}
