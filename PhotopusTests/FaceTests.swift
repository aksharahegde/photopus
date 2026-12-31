import CoreImage
import Foundation
import Testing
@testable import Photopus

/// Face edits, without any photo.
struct FaceRuleTests {
    private let photo = CGSize(width: 4000, height: 3000)
    private func portrait(middle: Double = 0.5, faces: [AutoFacts.Face]) -> AutoFacts {
        AutoFacts(middle: middle, hasPerson: true, subjects: 1, subjectShare: 0.2, subjectDepth: 0.5, focus: CGPoint(x: 0.5, y: 0.5), faces: faces)
    }
    private let box = CGRect(x: 0.4, y: 0.5, width: 0.1, height: 0.15)
    private func plan(_ f: AutoFacts) -> EditDocumentState {
        var s = EditDocumentState()
        s.source = SourceInfo(fingerprint: "x", width: Int(photo.width), height: Int(photo.height))
        return AutoEdit.plan(f, for: s)
    }
    private func face(_ s: EditDocumentState) -> [LocalEdit] { s.localEdits.filter { $0.name.hasPrefix("Face") } }

    /// Evenly lit skin runs from about −2.1 EV (L* 25) to +1.2 EV (L* 70), and the eyes and brows in the box pull it down a
    /// little more. None of it is lifted, whatever is behind it, a white wall or the sky included.
    @Test(arguments: [0, 1, 2.2, 2.5, 4]) func evenLightIsLeftAloneWhateverTheSkin(_ around: Double) {
        for skin in [1.2, 0.6, 0, -0.6, -1.0, -1.5, -2.1, -2.4] {
            var f = portrait(middle: around, faces: [.init(box: box, light: skin, shade: 0.8)])
            f.aroundFaces = around
            #expect(face(plan(f)).isEmpty, "skin \(skin) against \(around)")
        }
    }

    @Test func aFaceInShadowIsDodged() throws {
        let edits = face(plan(portrait(middle: 0.5, faces: [.init(box: box, light: -3)])))
        let edit = try #require(edits.first)
        #expect(edits.count == 1 && edit.name == "Face" && edit.adjustments.exposure == 0.25 && edit.adjustments.shadows == 8 && edit.isAuto == true)
        guard case .radialGradient(let center, let radii, _, let feather, let inverted) = edit.mask else { Issue.record("not a radial"); return }
        #expect(center == CGPoint(x: 0.45, y: 0.575) && !inverted && feather == 0.6)
        #expect(abs(radii.width - 0.1 * 0.7) < 1e-9 && abs(radii.height - 0.15 * 0.75 * 0.9) < 1e-9, "fractions of the long edge")
        let deep = face(plan(portrait(middle: 0.5, faces: [.init(box: box, light: -9)]))).first?.adjustments
        #expect(deep?.exposure == 0.4 && deep?.shadows == 12)
        #expect(face(plan(portrait(middle: 0.5, faces: [.init(box: box, light: -2.6)]))).isEmpty, "too little to be worth an edit")
    }

    /// Half the face in a hat's or a wall's shadow: the same skin against itself, whatever its tone.
    @Test func aShadowAcrossTheFaceIsDodged() {
        for skin in [1.0, -2.0] {
            let edit = face(plan(portrait(faces: [.init(box: box, light: skin, shade: 1.6)]))).first?.adjustments
            #expect(edit?.exposure == 0.3 && edit?.shadows == 9, "skin \(skin)")
        }
    }

    /// A close-up face in shadow darkens the middle of the photo too, so the face is measured against what is around it.
    @Test func measuredAgainstTheSceneAroundTheFace() {
        var f = portrait(middle: -1, faces: [.init(box: box, light: -3.2)])
        #expect(face(plan(f)).isEmpty)
        f.aroundFaces = 0.5
        #expect(face(plan(f)).first?.adjustments.exposure == 0.35)
    }

    @Test func notAtNightNorOutsidePortraits() {
        let dark = AutoFacts.Face(box: box, light: -4)
        #expect(face(plan(AutoFacts(middle: 0.5, faces: [dark]))).isEmpty, "not a portrait")
        var night = portrait(faces: [dark])
        night.labels = ["concert": 0.9]
        #expect(face(plan(night)).isEmpty)
    }

    @Test func notOutsideTheCropNorOnTheUsersOwnDodge() {
        let f = portrait(faces: [.init(box: box, light: -4)])
        var s = EditDocumentState()
        s.source = SourceInfo(fingerprint: "x", width: Int(photo.width), height: Int(photo.height))
        s.crop.normalizedRect = CGRect(x: 0.6, y: 0, width: 0.4, height: 1)
        #expect(face(AutoEdit.plan(f, for: s)).isEmpty, "cropped away")
        // Moving Auto's dodge makes it the user's: the next Auto leaves it, and does not add a second.
        var once = plan(f)
        let id = face(once)[0].id
        once[edit: id].mask = .radialGradient(center: CGPoint(x: 0.46, y: 0.58), radii: CGSize(width: 0.1, height: 0.1), rotation: 0, feather: 0.6, inverted: false)
        let twice = AutoEdit.plan(f, for: once)
        #expect(once[edit: id].isAuto == nil && face(twice).count == 1 && twice[edit: id] == once[edit: id])
    }

    @Test func oneEditEachAndTwiceIsTheSameAsOnce() {
        let f = portrait(faces: [.init(box: box, light: -3), .init(box: box.offsetBy(dx: 0.3, dy: 0), light: -3.5), .init(box: box.offsetBy(dx: -0.3, dy: 0), light: 0.5)])
        let once = plan(f)
        #expect(face(once).map(\.name) == ["Face", "Face 2"])
        #expect(AutoEdit.plan(f, for: once) == once)
        // When the faces move, as after a new crop, the old edits go.
        let moved = portrait(faces: [.init(box: box.offsetBy(dx: 0, dy: -0.2), light: -3)])
        #expect(face(AutoEdit.plan(moved, for: once)).count == 1)
    }

    @Test(arguments: [1e300, -1e300, .infinity, -.infinity, .nan] as [Double]) func anyNumbers(_ v: Double) {
        let s = plan(portrait(middle: v, faces: [.init(box: CGRect(x: v, y: v, width: v, height: v), light: v), .init(box: box, light: v)]))
        #expect(s == s.checked)
    }
}

/// Faces darkened by 2.5 EV through the app's own radial edit, like a hat's shadow or a window behind. Uses the portraits in PHOTOPUS_TEST_PHOTOS.
@Suite(.serialized)
struct FaceRealPhotoTests {
    @Test(.enabled(if: !Fixtures.real.isEmpty, "needs the test photos"))
    func shadowedFacesAreLiftedAndOthersLeftAlone() async throws {
        var tried: [String: Int] = [:], lifted: [String: Int] = [:]
        for url in Fixtures.real {
            let photo = try Photo(url: url), f = await AutoFacts.look(at: photo)
            guard AutoEdit.kind(f) == .portrait, let face = f.faces.first, face.box.width * face.box.height >= 0.01 else { continue }
            var plain = EditDocumentState()
            plain.source = SourceInfo(fingerprint: "x", width: Int(photo.size.width), height: Int(photo.size.height))
            #expect(!AutoEdit.plan(f, for: plain).localEdits.contains { $0.name.hasPrefix("Face") }, "\(url.lastPathComponent) is in even light")

            // Even shade over the face, as from a window behind, and a hat brim's shadow over half of it.
            let long = max(photo.size.width, photo.size.height), b = face.box
            let even = Mask.radialGradient(center: CGPoint(x: b.midX, y: b.midY), radii: CGSize(width: b.width * photo.size.width / long * 0.8, height: b.height * photo.size.height / long),
                                           rotation: 0, feather: 0.5, inverted: false)
            let brim = Mask.linearGradient(start: CGPoint(x: b.midX, y: b.midY + b.height * 0.05), end: CGPoint(x: b.midX, y: b.midY - b.height * 0.05), feather: 1)
            for (mask, name) in [(even, "even"), (brim, "half")] {
                var shade = plain
                shade.localEdits = [LocalEdit(name: "Shade", mask: mask, adjustments: LayerAdjustment(exposure: -2))]
                let file = Fixtures.folder.appending(path: "shade-\(UUID()).jpg")
                defer { try? FileManager.default.removeItem(at: file) }
                try Renderer.shared.export.writeJPEGRepresentation(of: Renderer.shared.finished(photo, shade, size: .preview, headroom: 1).settingProperties([:]), to: file, colorSpace: Renderer.displayP3)
                let dark = try Photo(url: file), g = await AutoFacts.look(at: dark)
                var state = EditDocumentState()
                state.source = SourceInfo(fingerprint: "y", width: Int(dark.size.width), height: Int(dark.size.height))
                let lift = AutoEdit.plan(g, for: state).localEdits.first { $0.name.hasPrefix("Face") }?.adjustments.exposure
                print("value face \(name) \(url.lastPathComponent): face \(face.light) shade \(face.shade) → \(g.faces.first.map { "\($0.light) shade \($0.shade)" } ?? "none") around \(g.aroundFaces ?? .nan), lift \(lift ?? 0)")
                if g.faces.isEmpty { continue } // too dark for Vision to see a face: nothing to dodge
                tried[name, default: 0] += 1
                if (lift ?? 0) > 0 { lifted[name, default: 0] += 1 }
            }
        }
        // A shadow across the face is the same skin against itself, so most are lifted. Even shade leaves only the face's level
        // to go on, and a light face in it can be as bright as darker skin in even light, which must never be lifted: few are.
        print("value face lifted \(lifted) of \(tried)")
        #expect(tried["half", default: 0] > 0 && lifted["half", default: 0] * 2 >= tried["half", default: 0])
    }
}
