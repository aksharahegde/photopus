import CoreImage
import Foundation
import Testing
@testable import Photopus

/// `Preset.apply`, without any photo.
struct PresetTests {
    @Test func namesAreUniqueAndEveryGroupHasSome() {
        #expect(Set(Preset.all.map(\.id)).count == Preset.all.count && Preset.all.count == 21)
        #expect(Set(Preset.all.map(\.group)) == Set(Preset.Group.allCases).subtracting([.mine]))
        #expect(Preset.all.allSatisfy { $0.hasAmount == ($0.group != .mono) })
    }

    /// Phase 41: a saved preset keeps what a preset can hold, and applies back. Never in the real defaults.
    @Test func yourPresetsSaveApplyAndDelete() throws {
        let suite = "PresetTests.\(UUID().uuidString)", defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        var look = EditDocumentState()
        look.globalAdjustments.contrast = 30
        look.globalAdjustments.shadowGrade = ToneGrade(hue: 0.5, saturation: 0.2)
        (look.vignette.enabled, look.vignette.intensity) = (true, -40)
        look.localEdits = [LocalEdit(name: "Subject", mask: .subject)]
        let saved = try #require(Preset.save("Beach", from: look, in: defaults))
        #expect(saved.name == "Beach" && saved.group == .mine && saved.hasAmount && Preset.all.count == 21)
        let applied = saved.apply(to: EditDocumentState())
        #expect(applied.globalAdjustments == look.globalAdjustments && applied.vignette.intensity == -40 && applied.localEdits.isEmpty)
        Preset.delete(saved.id, in: defaults)
        #expect(Preset.mine(in: defaults).isEmpty)

        // What can't be read is never overwritten.
        defaults.set(Data("not json".utf8), forKey: Preset.mineKey)
        #expect(Preset.save("Lost", from: look, in: defaults) == nil && defaults.data(forKey: Preset.mineKey) == Data("not json".utf8))
    }

    /// On untouched edits, a preset is exactly its row in docs/presets.md.
    @Test func onAFreshPhotoAPresetIsItsValues() {
        for preset in Preset.all {
            let s = preset.apply(to: EditDocumentState())
            #expect(s.globalAdjustments == preset.adjustments, "\(preset.name)")
            #expect(s.monochrome.enabled == (preset.monochrome != nil) && s.vignette.enabled == (preset.vignette != 0), "\(preset.name)")
            if preset.vignette != 0 { #expect(s.vignette.intensity == preset.vignette) }
            if let style = preset.monochrome { #expect(s.monochrome.shown == style) }
        }
        let teal = Preset.named("Teal & Orange")!.apply(to: EditDocumentState()).globalAdjustments
        #expect(teal.shadowGrade == ToneGrade(hue: 0.53, saturation: 0.30) && teal.contrast == 20)
    }

    /// Your edits stay: a preset adds to them, within each slider's range, and never replaces a wheel you set.
    @Test func addsToYourEditsWithinRange() throws {
        var mine = EditDocumentState()
        mine.globalAdjustments.exposure = 4.9
        mine.globalAdjustments.contrast = 95
        mine.globalAdjustments.shadows = 12
        mine.globalAdjustments.shadowGrade = ToneGrade(hue: 0.2, saturation: 0.3)
        mine.vignette = Vignette(enabled: true, intensity: 40)
        mine.localEdits = [LocalEdit(name: "Subject", mask: .subject, adjustments: LayerAdjustment(exposure: 1))]
        mine.lensBlur = LensBlur(enabled: true, intensity: 60)
        mine.crop.normalizedRect = CGRect(x: 0.1, y: 0.1, width: 0.5, height: 0.5)

        let airy = try #require(Preset.named("Light & Airy")).apply(to: mine).globalAdjustments
        #expect(airy.exposure == 5 && airy.contrast == 80 && airy.shadows == 42)
        let dramatic = try #require(Preset.named("Dramatic Cool")).apply(to: mine)
        #expect(dramatic.globalAdjustments.contrast == 100 && dramatic.globalAdjustments.shadowGrade == mine.globalAdjustments.shadowGrade)
        #expect(dramatic.vignette == mine.vignette, "your vignette wins")
        for preset in Preset.all {
            let s = preset.apply(to: mine)
            #expect(s.localEdits == mine.localEdits && s.lensBlur == mine.lensBlur && s.crop == mine.crop, "\(preset.name)")
        }
    }

    /// At 0% the blend Amount uses gives back the edits before the preset, B&W included, as long as Mono presets have no Amount.
    @Test func amountBlendsBetweenBeforeAndThePreset() throws {
        var before = EditDocumentState()
        before.globalAdjustments.exposure = 0.5
        let full = try #require(Preset.named("Moody")).apply(to: before)
        #expect(AutoEdit.blend(before, full, amount: 0) == before && AutoEdit.blend(before, full, amount: 1) == full)
        let half = AutoEdit.blend(before, full, amount: 0.5)
        #expect(abs(half.globalAdjustments.exposure - 0.35) < 1e-9 && half.globalAdjustments.saturation == -12.5)
        #expect(abs(half.vignette.intensity + 12.5) < 1e-9)
        let mono = try #require(Preset.named("Noir")).apply(to: before)
        #expect(AutoEdit.blend(before, mono, amount: 0).monochrome.enabled, "why Mono presets have no Amount")
    }
}

/// Presets in the editor: choosing, Amount, undo and Taste.
@MainActor
struct PresetEditorTests {
    private func editor() async -> Editor {
        let editor = Editor()
        await editor.load(Fixtures.jpeg, editsFolder: Fixtures.folder.appending(path: UUID().uuidString))
        return editor
    }

    @Test func presetsReplaceEachOtherAndOriginalGivesBackBefore() async throws {
        let editor = await editor()
        editor.change("Exposure") { $0.globalAdjustments.exposure = 0.4 }
        let before = editor.state, vivid = try #require(Preset.named("Vivid")), noir = try #require(Preset.named("Noir"))
        #expect(editor.appliedPreset == nil && editor.presetAmount == nil)

        editor.choosePreset(vivid)
        #expect(editor.appliedPreset == vivid && editor.presetAmount == 1 && editor.undoSteps.last?.name == "Preset Vivid")
        #expect(editor.state == vivid.apply(to: before))
        editor.choosePreset(noir)
        #expect(editor.state == noir.apply(to: before), "from the same before, not on top of Vivid")
        #expect(editor.appliedPreset == noir && editor.presetAmount == nil, "Mono has no Amount")
        editor.choosePreset(vivid)
        #expect(!editor.state.monochrome.enabled, "B&W goes off again, as it was before")

        editor.choosePreset(vivid)
        #expect(editor.state == before && editor.appliedPreset == nil && editor.undoSteps.last?.name == Editor.removePresetName, "choosing it again removes it")
        editor.undo()
        #expect(editor.appliedPreset == vivid)
        editor.removePreset()
        #expect(editor.state == before)
    }

    @Test func amountIsAnUndoStepAndGoesAfterAnotherChange() async throws {
        let editor = await editor()
        let before = editor.state, film = try #require(Preset.named("Warm Film"))
        editor.choosePreset(film)
        let full = editor.state

        editor.setPresetAmount(0.3, isDone: false)
        #expect(editor.presetAmount == 0.3 && editor.undoSteps.count == 1, "live while dragging")
        editor.setPresetAmount(0.6, isDone: true)
        #expect(editor.presetAmount == 0.6 && editor.undoSteps.last?.name == Editor.presetAmountName)
        #expect(editor.state == AutoEdit.blend(before, full, amount: 0.6))
        editor.setPresetAmount(0, isDone: true)
        #expect(editor.state == before && editor.appliedPreset == film, "0% still counts as chosen")

        editor.undo()
        #expect(editor.presetAmount == 0.6)
        editor.undo()
        #expect(editor.presetAmount == 1 && editor.state == full)

        // Another preset while one is lowered starts again from before.
        editor.setPresetAmount(0.5, isDone: true)
        let vivid = try #require(Preset.named("Vivid"))
        editor.choosePreset(vivid)
        #expect(editor.state == vivid.apply(to: before) && editor.presetAmount == 1)

        editor.change("Shadows") { $0.globalAdjustments.shadows = 5 }
        #expect(editor.appliedPreset == nil && editor.presetAmount == nil && editor.state.globalAdjustments.saturation == 20, "the look stays in the sliders")
        editor.setPresetAmount(0.1, isDone: true)
        editor.removePreset()
        #expect(editor.state.globalAdjustments.saturation == 20 && editor.state.globalAdjustments.shadows == 5, "nothing to blend or remove any more")
        editor.undo()
        #expect(editor.appliedPreset == vivid)
    }

    /// Phase 39: pointing at a tile shows the look on the canvas and changes nothing else.
    @Test func previewingChangesNothing() async throws {
        let editor = await editor()
        let before = editor.state, vivid = try #require(Preset.named("Vivid")), film = try #require(Preset.named("Warm Film"))
        editor.previewedPreset = vivid.id
        #expect(editor.visibleState.globalAdjustments == vivid.apply(to: before).globalAdjustments)
        #expect(editor.state == before && editor.undoSteps.isEmpty)
        editor.choosePreset(film)
        editor.previewedPreset = ""
        #expect(editor.visibleState.globalAdjustments == before.globalAdjustments, "Original shows the photo under the applied preset")
        editor.tab = .adjust
        editor.tab = .effects
        #expect(editor.previewedPreset == nil)
    }

    /// Steps that change nothing still count, or the preset could neither be removed at 0% nor show as chosen.
    @Test func presetsThatChangeNothingStillCount() async throws {
        let editor = await editor()
        let before = editor.state, moody = try #require(Preset.named("Moody")), noir = try #require(Preset.named("Noir"))
        editor.choosePreset(moody)
        editor.setPresetAmount(0, isDone: true)
        #expect(editor.state == before)
        editor.removePreset()
        #expect(editor.appliedPreset == nil && editor.presetAmount == nil && editor.undoSteps.last?.name == Editor.removePresetName)

        editor.choosePreset(noir)
        editor.change("Shadows") { $0.globalAdjustments.shadows = 5 }
        editor.choosePreset(noir)
        #expect(editor.appliedPreset == noir, "already Noir, and still shown as chosen")
    }

    /// Auto Amount and Preset Amount never show together: the last one used wins.
    @Test func autoAndPresetsTakeTurns() async throws {
        let editor = await editor()
        let portrait = AutoFacts(middle: -2, hasPerson: true, subjects: 1, subjectShare: 0.2, subjectDepth: 0.5, focus: CGPoint(x: 0.4, y: 0.6))
        editor.choosePreset(try #require(Preset.named("Vivid")))
        editor.applyAuto(portrait)
        #expect(editor.autoAmount == 1 && editor.presetAmount == nil)
        editor.choosePreset(try #require(Preset.named("Moody")))
        #expect(editor.autoAmount == nil && editor.presetAmount == 1)
    }

    /// A preset is a look, not taste: choosing one after Auto teaches Auto nothing.
    @Test func tasteLeavesOutPresets() async throws {
        let portrait = AutoFacts(middle: -2, hasPerson: true, subjects: 1, subjectShare: 0.2, subjectDepth: 0.5, focus: CGPoint(x: 0.4, y: 0.6))
        let editor = await editor()
        editor.applyAuto(portrait)
        editor.change("Exposure") { $0.globalAdjustments.exposure += 0.3 }
        let learned = try #require(editor.taste.taste.samples.first)
        editor.choosePreset(try #require(Preset.named("Vivid Warm")))
        editor.setPresetAmount(0.7, isDone: true)
        #expect(editor.taste.taste.samples == [learned])
        editor.choosePreset(try #require(Preset.named("Moody")))
        #expect(editor.taste.taste.samples.count == 1)
        let withMoody = try #require(editor.taste.taste.samples.first)
        #expect(abs(withMoody.offset.exposure - learned.offset.exposure) < 1e-9 && abs(withMoody.offset.saturation - learned.offset.saturation) < 1e-9)
        // Sliders you move after the preset still count.
        editor.change("Shadows") { $0.globalAdjustments.shadows += 10 }
        #expect(abs((editor.taste.taste.samples.first?.offset.shadows ?? 0) - learned.offset.shadows - 10) < 1e-9)
    }
}

/// Every preset on every kind of photo, and how long the thumbnails take.
@Suite(.serialized)
struct PresetRenderTests {
    @Test(arguments: [Fixtures.jpeg, Fixtures.heif, Fixtures.hdr] + Fixtures.real.filter { !["jpg", "heic"].contains($0.pathExtension.lowercased()) }.prefix(1))
    func everyPresetRenders(_ url: URL) throws {
        let photo = try Photo(url: url)
        var base = EditDocumentState()
        base.dynamicRange = photo.isHDR ? .hdr : .sdr
        for preset in Preset.all {
            let values = Renderer.shared.finished(photo, preset.apply(to: base), size: .preview, headroom: 2.5).pixels(fit: CGSize(width: 120, height: 80))
            #expect(values.allSatisfy { $0.isFinite && $0 >= 0 && $0 <= 2.502 }, "\(preset.name)")
            if photo.isHDR { #expect(values.max()! > 1.2, "\(preset.name) keeps HDR") }
        }
    }
}

struct PresetSpeedTests {
    /// All 22 tiles, one after another, as the Effects tab draws them.
    @Test func thumbnailsAreQuick() throws {
        let photo = try Photo(url: Fixtures.jpeg), base = EditDocumentState()
        _ = PresetsCard.picture(photo, base) // the proxy, made when the photo opens
        let start = ContinuousClock.now
        let pictures = ([nil] + Preset.all).map { PresetsCard.picture(photo, $0?.apply(to: base) ?? base) }
        let time = ContinuousClock.now - start
        print("preset thumbnails: \(time)")
        #expect(pictures.allSatisfy { $0?.width == 160 })
        #expect(time < .seconds(1))
    }
}

/// For tuning by eye: with PHOTOPUS_PRESET_SHEET set to a folder, writes every preset on every photo in PHOTOPUS_TEST_PHOTOS.
struct PresetSheet {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["PHOTOPUS_PRESET_SHEET"] != nil))
    func write() throws {
        let folder = URL(filePath: ProcessInfo.processInfo.environment["PHOTOPUS_PRESET_SHEET"]!)
        for url in Fixtures.real {
            let photo = try Photo(url: url), out = folder.appending(path: url.deletingPathExtension().lastPathComponent)
            try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
            var base = EditDocumentState()
            base.dynamicRange = photo.isHDR ? .hdr : .sdr
            for preset in [nil] + Preset.all {
                let image = Renderer.shared.finished(photo, preset?.apply(to: base) ?? base, size: .preview, headroom: 1), e = image.extent
                let small = image.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY))
                    .applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: 480 / max(e.width, e.height)])
                try Renderer.shared.export.writeJPEGRepresentation(of: small.cropped(to: CGRect(origin: .zero, size: CGSize(width: (small.extent.width).rounded(.down), height: (small.extent.height).rounded(.down)))),
                                                                   to: out.appending(path: (preset?.id ?? "Original") + ".jpg"), colorSpace: Renderer.displayP3)
            }
        }
    }
}
