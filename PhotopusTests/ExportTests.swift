import AppKit
import CoreImage
import SwiftUI
import Testing
import UniformTypeIdentifiers
@testable import Photopus

private let formats = ExportSettings.Format.allCases

private func properties(_ url: URL) throws -> [CFString: Any] {
    let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
    #expect(CGImageSourceGetType(source).map { $0 as String } == UTType(filenameExtension: url.pathExtension)?.identifier)
    return try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
}
private func target(_ format: ExportSettings.Format) -> URL {
    Fixtures.folder.appending(path: "\(UUID().uuidString).\(format.type.preferredFilenameExtension!)")
}

struct ExportFileTests {
    private let turned = Crop(normalizedRect: CGRect(x: 0.2, y: 0.2, width: 0.6, height: 0.5), rotationDegrees: 7)

    @Test(arguments: formats, [ExportSettings.Profile.displayP3, .sRGB]) func filesReopen(_ format: ExportSettings.Format, _ profile: ExportSettings.Profile) throws {
        let photo = try Photo(url: Fixtures.hdr), url = target(format), size = CGSize(width: 150, height: 100)
        var state = EditDocumentState(globalAdjustments: LayerAdjustment(contrast: 20, saturation: -30))
        state.dynamicRange = .hdr
        try Renderer.shared.write(photo, state, ExportSettings(format: format, quality: 95, profile: profile), to: url)
        let p = try properties(url)
        #expect(p[kCGImagePropertyPixelWidth] as? Int == 3000 && p[kCGImagePropertyPixelHeight] as? Int == 2000)
        #expect(p[kCGImagePropertyDepth] as? Int == [.jpeg: 8, .heif: 10, .png: 8, .tiff: 16][format])
        #expect(p[kCGImagePropertyHasAlpha] as? Bool != true)
        #expect((p[kCGImagePropertyProfileName] as? String)?.contains(profile == .sRGB ? "sRGB" : "Display P3") == true)
        // The same picture in every format and profile. The colours here are inside sRGB, or nearly.
        let saved = try #require(CIImage(contentsOf: url)).pixels(fit: size), expected = Renderer.shared.finished(photo, state, size: .full, headroom: 1).pixels(fit: size)
        let difference = zip(saved, expected).map { abs($0 - $1) }.sorted()
        print("value export \(format) \(profile): 99% \(difference[difference.count * 99 / 100]), most \(difference.last!)")
        #expect(difference[difference.count * 99 / 100] < 0.01)
        // HDR where the format has it.
        let headroom = try #require(CIImage(contentsOf: url, options: [.expandToHDR: true])).contentHeadroom
        let brightest = Renderer.shared.brightest(Renderer.shared.finished(photo, state, size: .full, headroom: nil))
        #expect(format.canBeHDR ? abs(Double(headroom) / brightest - 1) < 0.1 : headroom <= 1, "\(headroom), not \(brightest)")
    }

    @Test(arguments: [ExportSettings.Format.jpeg, .heif]) func hdrCanBeTurnedOff(_ format: ExportSettings.Format) throws {
        let photo = try Photo(url: Fixtures.hdr), with = target(format), without = target(format), size = CGSize(width: 150, height: 100)
        var state = EditDocumentState()
        state.dynamicRange = .hdr
        try Renderer.shared.write(photo, state, ExportSettings(format: format), to: with)
        try Renderer.shared.write(photo, state, ExportSettings(format: format, hdr: false), to: without)
        #expect(try #require(CIImage(contentsOf: without, options: [.expandToHDR: true])).contentHeadroom <= 1)
        let a = try #require(CIImage(contentsOf: with)).pixels(fit: size), b = try #require(CIImage(contentsOf: without)).pixels(fit: size)
        #expect(zip(a, b).allSatisfy { abs($0 - $1) < 0.01 }, "the normal picture is the same either way")
    }

    @Test func sizes() {
        let photo = CGSize(width: 3000, height: 4001)
        func size(_ s: ExportSettings.Size, _ edge: Int = 0) -> CGSize { ExportSettings(size: s, customEdge: edge).pixels(for: photo) }
        #expect(size(.full) == photo && size(.large) == photo && size(.custom, 99999) == photo)
        #expect(size(.medium) == CGSize(width: 1536, height: 2048))
        #expect(size(.custom, 1000) == CGSize(width: 750, height: 1000))
        #expect(size(.custom, -5) == size(.custom, 16) && size(.custom, 16).height == 16)
        #expect(ExportSettings(size: .custom, customEdge: 16).pixels(for: CGSize(width: 9000, height: 20)).height == 1)
    }

    /// Resized, cropped and turned, in both halves of an HDR file.
    @Test(arguments: [Crop(), Crop(normalizedRect: CGRect(x: 0.2, y: 0.2, width: 0.6, height: 0.5), rotationDegrees: 7)], [ExportSettings.Format.tiff, .jpeg])
    func smallerExports(_ crop: Crop, _ format: ExportSettings.Format) throws {
        let photo = try Photo(url: Fixtures.hdr), url = target(format), settings = ExportSettings(format: format, quality: 98, size: .custom, customEdge: 700)
        var state = EditDocumentState()
        (state.dynamicRange, state.crop) = (.hdr, crop)
        try Renderer.shared.write(photo, state, settings, to: url)
        let expected = settings.pixels(for: Renderer.fullSize(photo, state)), size = CGSize(width: 70, height: (expected.height / 10).rounded(.down))
        for hdr in format == .jpeg ? [false, true] : [false] {
            let saved = try #require(CIImage(contentsOf: url, options: [.expandToHDR: hdr]))
            #expect(saved.extent.size == expected && max(expected.width, expected.height) == 700)
            let full = Renderer.shared.finished(photo, state, size: .full, headroom: hdr ? nil : 1), a = saved.pixels(fit: size), b = full.pixels(fit: size)
            let difference = zip(a, b).map { abs($0 - $1) }.sorted()
            print("value small \(format) hdr \(hdr) turned \(crop.rotationDegrees): 95% \(difference[difference.count * 95 / 100])")
            #expect(difference[difference.count * 95 / 100] < 0.03)
            #expect(stride(from: 3, to: a.count, by: 4).allSatisfy { a[$0] > 0.999 }, "no see-through border")
        }
    }

    // MARK: What a file says about the photo

    /// A photo with everything personal a camera or another app could have written.
    static let personal: URL = {
        let url = Fixtures.folder.appending(path: "personal.jpg"), xmp = CGImageMetadataCreateMutable()
        let to = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
        let image = Fixtures.scene(width: 300, height: 200), picture = Renderer.shared.export.createCGImage(image, from: image.extent, format: .RGBA8, colorSpace: Renderer.displayP3)!
        CGImageMetadataSetValueWithPath(xmp, nil, "dc:creator" as CFString, ["SECRET"] as CFArray)
        CGImageDestinationAddImage(to, picture, [
            kCGImagePropertyOrientation: 6,
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: "Camera Maker", kCGImagePropertyTIFFModel: "Model One", kCGImagePropertyTIFFArtist: "SECRET", kCGImagePropertyTIFFCopyright: "SECRET"],
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifFNumber: 2.8, kCGImagePropertyExifISOSpeedRatings: [200], kCGImagePropertyExifDateTimeOriginal: "2026:12:24 11:46:01", kCGImagePropertyExifLensModel: "Lens 35",
                                             kCGImagePropertyExifUserComment: "SECRET", kCGImagePropertyExifCameraOwnerName: "SECRET", kCGImagePropertyExifBodySerialNumber: "SECRET", kCGImagePropertyExifLensSerialNumber: "SECRET"],
            kCGImagePropertyIPTCDictionary: [kCGImagePropertyIPTCCity: "SECRET", kCGImagePropertyIPTCCaptionAbstract: "SECRET"],
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 12.5, kCGImagePropertyGPSLatitudeRef: "N", kCGImagePropertyGPSLongitude: 77.25, kCGImagePropertyGPSLongitudeRef: "E"],
        ] as CFDictionary)
        precondition(CGImageDestinationFinalize(to))
        return url
    }()

    @Test(arguments: formats, [false, true]) func metadata(_ format: ExportSettings.Format, _ location: Bool) throws {
        let photo = try Photo(url: Self.personal), url = target(format)
        #expect(photo.hasLocation && photo.size == CGSize(width: 200, height: 300))
        try Renderer.shared.write(photo, EditDocumentState(), ExportSettings(format: format, includesLocation: location), to: url)
        let p = try properties(url), exif = p[kCGImagePropertyExifDictionary] as? [CFString: Any], tiff = p[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        #expect(exif?[kCGImagePropertyExifFNumber] as? Double == 2.8 && exif?[kCGImagePropertyExifLensModel] as? String == "Lens 35")
        #expect(exif?[kCGImagePropertyExifDateTimeOriginal] as? String == "2026:12:24 11:46:01")
        #expect(tiff?[kCGImagePropertyTIFFModel] as? String == "Model One" && tiff?[kCGImagePropertyTIFFSoftware] as? String == "Photopus")
        #expect(p[kCGImagePropertyOrientation] as? Int ?? 1 == 1 && p[kCGImagePropertyPixelWidth] as? Int == 200, "upright")
        #expect((p[kCGImagePropertyGPSDictionary] != nil) == location)
        if location { #expect((p[kCGImagePropertyGPSDictionary] as? [CFString: Any])?[kCGImagePropertyGPSLatitude] as? Double == 12.5) }
        // Whatever place it could hide in, including XMP.
        var tags = "\(p)"
        if let source = CGImageSourceCreateWithURL(url as CFURL, nil), let xmp = CGImageSourceCopyMetadataAtIndex(source, 0, nil) {
            CGImageMetadataEnumerateTagsUsingBlock(xmp, nil, [kCGImageMetadataEnumerateRecursively: true] as CFDictionary) { path, tag in
                tags += "\(path) \(CGImageMetadataTagCopyValue(tag).map { "\($0)" } ?? "")"
                return true
            }
        }
        #expect(!tags.contains("SECRET") && tags.contains("GPSL") == location)
        #expect(try Data(contentsOf: url).range(of: Data("SECRET".utf8)) == nil)
    }

    @Test func rawKeepsItsCameraButNotItsSerialNumber() throws {
        guard let raw = Fixtures.real.first(where: { $0.pathExtension == "nef" }) else { return }
        let url = target(.jpeg)
        try Renderer.shared.write(Photo(url: raw), EditDocumentState(), ExportSettings(size: .medium), to: url)
        let p = try properties(url)
        #expect((p[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[kCGImagePropertyTIFFModel] != nil && (p[kCGImagePropertyExifDictionary] as? [CFString: Any])?[kCGImagePropertyExifExposureTime] != nil)
        #expect(p[kCGImagePropertyExifAuxDictionary] == nil && !"\(p)".contains("Serial") && !"\(p)".contains("UserComment"))
    }

    @Test func failuresAreExplained() throws {
        let folder = Fixtures.folder.appending(path: "Holiday"), file = folder.appending(path: "a.jpg")
        func wrapped(_ e: any Error) -> NSError { NSError(domain: "CI", code: 3, userInfo: [NSUnderlyingErrorKey: e as NSError]) }
        #expect(ExportError.text(wrapped(CocoaError(.fileWriteUnknown)), target: file).contains("no longer available"))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        #expect(ExportError.text(wrapped(CocoaError(.fileWriteOutOfSpace)), target: file).contains("enough free space"))
        #expect(ExportError.text(wrapped(wrapped(POSIXError(.ENOSPC))), target: file).contains("enough free space"))
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path) }
        #expect(throws: (any Error).self) { try Renderer.shared.write(Photo(url: Fixtures.jpeg), .init(), .init(), to: file) }
        #expect(ExportError.text(wrapped(CocoaError(.fileWriteNoPermission)), target: file).contains("can’t write to the folder “Holiday”"))
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
    }
}

@MainActor @Suite(.serialized)
struct ExportEditorTests {
    private struct Place {
        let folder = Fixtures.folder.appending(path: UUID().uuidString), photo: URL
        init(_ source: URL = Fixtures.jpeg) throws {
            photo = folder.appending(path: "photo." + source.pathExtension)
            try FileManager.default.createDirectory(at: folder.appending(path: "other"), withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: source, to: photo)
        }
        var edits: URL { folder.appending(path: "edits") }
        func has(_ path: String) -> Bool { FileManager.default.fileExists(atPath: folder.appending(path: path).path) }
        @MainActor func open(_ url: URL? = nil) async -> Editor {
            let editor = Editor()
            await editor.load(url ?? photo, editsFolder: edits)
            return editor
        }
    }

    @Test(arguments: [Fixtures.hdr] + Fixtures.real.filter { $0.pathExtension == "nef" }) func aMovedPhotoStaysWhole(_ source: URL) async throws {
        let place = try Place(source), editor = await place.open(), ext = source.pathExtension
        let before = place.folder.appending(path: "before.jpg"), after = place.folder.appending(path: "after.jpg")
        editor.change("Exposure") { $0.globalAdjustments.exposure = 1 }
        await editor.export(to: before)
        editor.photo?.releaseFull()
        Sidecar.waitForSaves()
        // Moved and renamed, without its edits.
        let new = place.folder.appending(path: "other/new name.\(ext)")
        try FileManager.default.moveItem(at: place.photo, to: new)
        await editor.export(to: after)
        #expect(editor.notice == nil && editor.url?.lastPathComponent == new.lastPathComponent)
        #expect(try Data(contentsOf: before) == Data(contentsOf: after))
        editor.change("Contrast") { $0.globalAdjustments.contrast = 10 }
        Sidecar.waitForSaves()
        #expect(await place.open(new).state == editor.state)
        // The original is protected in its new place too.
        await editor.export(to: new)
        #expect(editor.notice?.text.contains("can’t be replaced") == true)
        #expect(try Data(contentsOf: new) == Data(contentsOf: source))
    }

    @Test func aDeletedPhotoKeepsItsEdits() async throws {
        let place = try Place(), editor = await place.open(), data = try Data(contentsOf: place.photo)
        try FileManager.default.removeItem(at: place.photo)
        editor.change("Exposure") { $0.globalAdjustments.exposure = 1 }
        await editor.export(to: place.folder.appending(path: "out.jpg"))
        Sidecar.waitForSaves()
        #expect(editor.notice == nil && place.has("out.jpg"))
        // Put back, for example from the Trash.
        try data.write(to: place.photo)
        #expect(await place.open().state == editor.state)
    }

    @Test func openPhotosInOtherWindowsAreProtected() async throws {
        let one = try Place(), two = try Place(Fixtures.hdr), first = await one.open(), second = await two.open(), link = two.folder.appending(path: "link.jpg")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: two.photo)
        for url in [two.photo, link] {
            first.notice = nil
            await first.export(to: url)
            #expect(first.notice != nil)
        }
        // Also when that window has not noticed a move yet.
        let moved = two.folder.appending(path: "other/moved.jpg")
        try FileManager.default.moveItem(at: two.photo, to: moved)
        first.notice = nil
        await first.export(to: moved)
        #expect(first.notice != nil)
        #expect(try Data(contentsOf: moved) == Data(contentsOf: Fixtures.hdr) && second.url?.lastPathComponent == "moved.jpg")
    }

    @Test func cancelLeavesNothing() async throws {
        let place = try Place(Fixtures.hdr), editor = await place.open(), url = place.folder.appending(path: "out.jpg")
        try Data("old".utf8).write(to: url)
        editor.showsExport = true
        // Starts at once, so the export cannot be finished before it is cancelled.
        let running = Task.immediate { await editor.export(to: url) }
        #expect(editor.isExporting)
        #expect(Editor.exports.count >= 1)
        editor.cancelExport()
        #expect(!editor.isExporting && !editor.showsExport)
        // A new export may start at once, and is not disturbed by the old one ending.
        let next = place.folder.appending(path: "next.jpg")
        editor.showsExport = true
        await editor.export(to: next)
        await running.value
        #expect(try Data(contentsOf: url) == Data("old".utf8))
        #expect(place.has("next.jpg") && !editor.showsExport && !editor.isExporting && editor.notice == nil)
    }

    /// Changes made while an export runs do not get in.
    @Test func exportsTheMomentYouClicked() async throws {
        let place = try Place(), editor = await place.open(), a = place.folder.appending(path: "a.jpg"), b = place.folder.appending(path: "b.jpg")
        await editor.export(to: a)
        let running = Task { await editor.export(to: b) }
        while !editor.isExporting { await Task.yield() }
        editor.change("Exposure") { $0.globalAdjustments.exposure = 2 }
        await running.value
        #expect(try Data(contentsOf: a) == Data(contentsOf: b))
    }

    /// Phase 36: a finished export offers Show in Finder.
    @Test func aFinishedExportSaysWhere() async throws {
        let place = try Place(), editor = await place.open(), url = place.folder.appending(path: "done.jpg")
        await editor.export(to: url)
        #expect(editor.exported == url)
    }

    /// Phase 36: Share writes a JPEG of the edits, never with the location.
    @Test func sharingLeavesOutTheLocation() async throws {
        let place = try Place(ExportFileTests.personal), editor = await place.open()
        editor.change("Exposure") { $0.globalAdjustments.exposure = 1 }
        let shared = try #require(editor.shared), url = try await shared.file()
        #expect(url.lastPathComponent == "photo Edited.jpg")
        let p = try #require(CGImageSourceCreateWithURL(url as CFURL, nil).flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [CFString: Any] })
        #expect(p[kCGImagePropertyGPSDictionary] == nil && p[kCGImagePropertyPixelWidth] as? Int == 200)
    }

    @Test func aFailedExportKeepsTheSheet() async throws {
        let place = try Place(), editor = await place.open()
        editor.showsExport = true
        await editor.export(to: place.folder.appending(path: "missing/out.jpg"))
        #expect(editor.showsExport && !editor.isExporting && editor.notice?.text.contains("no longer available") == true)
    }

    /// Only a failing export here: a good one would really quit the tests.
    @Test func quittingWaitsForExports() async throws {
        let place = try Place(), editor = await place.open(), delegate = AppDelegate()
        let running = Task { await editor.export(to: place.folder.appending(path: "missing/out.jpg")) }
        while !editor.isExporting { await Task.yield() }
        #expect(delegate.applicationShouldTerminate(NSApp) == .terminateLater)
        await running.value
        try await Task.sleep(for: .milliseconds(100))
        #expect(editor.notice != nil)
    }
}
