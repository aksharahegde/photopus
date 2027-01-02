import CoreImage
import CoreTransferable
import ImageIO
import UniformTypeIdentifiers

/// What the export sheet offers.
struct ExportSettings: Codable, Equatable, Sendable {
    enum Format: String, Codable, CaseIterable, Sendable {
        case jpeg, heif, png, tiff

        var name: String { ["JPEG", "HEIF", "PNG", "TIFF (16-bit)"][Self.allCases.firstIndex(of: self)!] }
        var type: UTType { [.jpeg, .heic, .png, .tiff][Self.allCases.firstIndex(of: self)!] }
        var hasQuality: Bool { self == .jpeg || self == .heif }
        var canBeHDR: Bool { hasQuality }
    }
    enum Profile: String, Codable, Sendable {
        case displayP3, sRGB

        var space: CGColorSpace { self == .displayP3 ? Renderer.displayP3 : CGColorSpace(name: CGColorSpace.sRGB)! }
    }
    enum Size: String, Codable, Sendable { case full, large, medium, custom }

    static let smallestEdge = 16

    var format = Format.jpeg
    var quality = 90.0
    var profile = Profile.displayP3
    /// Only matters for HDR photos.
    var hdr = true
    var size = Size.full
    var customEdge = 3000
    var includesLocation = false

    /// Never larger than the photo.
    func pixels(for full: CGSize) -> CGSize {
        let edge = max(full.width, full.height)
        let wanted: CGFloat = switch size {
        case .full: edge
        case .large: 4096
        case .medium: 2048
        case .custom: CGFloat(max(customEdge, Self.smallestEdge))
        }
        let scale = min(wanted / edge, 1)
        return CGSize(width: max((full.width * scale).rounded(), 1), height: max((full.height * scale).rounded(), 1))
    }

    private static let key = "exportSettings"

    /// Location starts off every time, so it never slips out by habit.
    static var last: Self {
        get {
            var s = UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(Self.self, from: $0) } ?? Self()
            s.includesLocation = false
            return s
        }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: key) }
    }
}

enum ExportError: Error {
    case wouldReplaceOriginal

    /// What to tell the user. Core Image wraps the system's error in one of its own.
    static func text(_ error: any Error, target: URL) -> String {
        if error is ExportError { return "An open photo can’t be replaced. Choose a different name." }
        let folder = target.deletingLastPathComponent(), name = FileManager.default.displayName(atPath: folder.path)
        let causes = sequence(first: error as NSError) { $0.userInfo[NSUnderlyingErrorKey] as? NSError }
        if causes.contains(where: { $0.domain == NSCocoaErrorDomain && $0.code == NSFileWriteOutOfSpaceError || $0.domain == NSPOSIXErrorDomain && [ENOSPC, EDQUOT].contains(Int32($0.code)) }) {
            let disk = try? folder.resourceValues(forKeys: [.volumeLocalizedNameKey]).volumeLocalizedName
            return "There isn’t enough free space on “\(disk ?? name)”."
        }
        if !FileManager.default.fileExists(atPath: folder.path) { return "The folder “\(name)” is no longer available." }
        if !FileManager.default.isWritableFile(atPath: folder.path) { return "Photopus can’t write to the folder “\(name)”." }
        return "The file couldn’t be written. Try again, or choose a different folder."
    }
}

extension Photo {
    private var properties: [CFString: Any] {
        CGImageSourceCreateWithData(data as CFData, nil).flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [CFString: Any] } ?? [:]
    }

    var hasLocation: Bool { !((properties[kCGImagePropertyGPSDictionary] as? [CFString: Any] ?? [:]).isEmpty) }

    /// What an export says about the photo. A list of what to keep, so nothing personal slips through unnoticed.
    func metadata(location: Bool) -> [String: Any] {
        let all = properties
        func keep(_ group: CFString, _ keys: [CFString]) -> [CFString: Any] { (all[group] as? [CFString: Any] ?? [:]).filter { keys.contains($0.key) } }
        var tiff = keep(kCGImagePropertyTIFFDictionary, [kCGImagePropertyTIFFMake, kCGImagePropertyTIFFModel, kCGImagePropertyTIFFDateTime])
        tiff[kCGImagePropertyTIFFSoftware] = "Photopus"
        var kept: [CFString: Any] = [kCGImagePropertyTIFFDictionary: tiff, kCGImagePropertyOrientation: 1]
        kept[kCGImagePropertyExifDictionary] = keep(kCGImagePropertyExifDictionary, [
            kCGImagePropertyExifDateTimeOriginal, kCGImagePropertyExifDateTimeDigitized, kCGImagePropertyExifSubsecTimeOriginal, kCGImagePropertyExifSubsecTimeDigitized,
            kCGImagePropertyExifOffsetTime, kCGImagePropertyExifOffsetTimeOriginal, kCGImagePropertyExifOffsetTimeDigitized,
            kCGImagePropertyExifExposureTime, kCGImagePropertyExifFNumber, kCGImagePropertyExifISOSpeedRatings, kCGImagePropertyExifExposureBiasValue,
            kCGImagePropertyExifExposureProgram, kCGImagePropertyExifExposureMode, kCGImagePropertyExifMeteringMode, kCGImagePropertyExifFlash, kCGImagePropertyExifWhiteBalance,
            kCGImagePropertyExifShutterSpeedValue, kCGImagePropertyExifApertureValue, kCGImagePropertyExifMaxApertureValue, kCGImagePropertyExifBrightnessValue,
            kCGImagePropertyExifFocalLength, kCGImagePropertyExifFocalLenIn35mmFilm, kCGImagePropertyExifDigitalZoomRatio, kCGImagePropertyExifSceneCaptureType,
            kCGImagePropertyExifLensMake, kCGImagePropertyExifLensModel, kCGImagePropertyExifLensSpecification])
        if location { kept[kCGImagePropertyGPSDictionary] = all[kCGImagePropertyGPSDictionary] }
        return kept as [String: Any]
    }
}

extension Renderer {
    /// The size of the finished photo before any resizing.
    static func fullSize(_ photo: Photo, _ state: EditDocumentState) -> CGSize {
        Cut(state.crop, photo: photo.size, extent: CGRect(origin: .zero, size: photo.size)).visible.size
    }

    /// Writes the finished photo. HDR files are a normal picture plus a gain map, so they look right on both kinds of screen.
    /// Cancelling the task around it leaves nothing behind.
    func write(_ photo: Photo, _ state: EditDocumentState, _ settings: ExportSettings, to url: URL, protecting originals: [URL] = []) throws {
        // Two names can lead to the same file, so compare the files themselves.
        func identity(_ url: URL) -> (any NSObjectProtocol)? { try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier }
        if let target = identity(url), originals.contains(where: { identity($0)?.isEqual(target) == true }) { throw ExportError.wouldReplaceOriginal }

        let full = Self.fullSize(photo, state), size = settings.pixels(for: full)
        func resized(_ image: CIImage) -> CIImage {
            guard size != full else { return image }
            let y = size.height / full.height
            // Lanczos can dip below black at hard edges.
            return image.clampedToExtent().applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: y, kCIInputAspectRatioKey: size.width / full.width / y])
                .cropped(to: CGRect(origin: .zero, size: size))
                .applyingFilter("CIColorClamp", parameters: ["inputMaxComponents": CIVector(x: 1000, y: 1000, z: 1000, w: 1)])
        }
        let edited = photo.prepare(state)
        try Task.checkCancellation()
        var options: [CIImageRepresentationOption: Any] = [:]
        if settings.format.hasQuality { options[.init(rawValue: kCGImageDestinationLossyCompressionQuality as String)] = settings.quality / 100 }
        if settings.format.canBeHDR, settings.hdr, state.dynamicRange == .hdr {
            options[.hdrImage] = resized(finished(edited, headroom: nil)).settingProperties([:])
        }
        var image = resized(finished(edited, headroom: 1)).settingProperties(photo.metadata(location: settings.includesLocation))
        // Smooth changes over a clear sky would show as rings with only 256 levels.
        if settings.format == .jpeg || settings.format == .png, state.lensBlur.enabled || state.vignette.isActive { image = Kernels.dither(image) }

        // Write beside the target first, so a failed export never leaves a broken file.
        let folder = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: url, create: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let temporary = folder.appending(path: url.lastPathComponent), space = settings.profile.space
        try Task.checkCancellation()
        switch settings.format {
        case .jpeg: try export.writeJPEGRepresentation(of: image, to: temporary, colorSpace: space, options: options)
        case .heif: try export.writeHEIF10Representation(of: image, to: temporary, colorSpace: space, options: options)
        case .png:
            if let data = PNG.data(image, space) { try data.write(to: temporary) } else { try export.writePNGRepresentation(of: image, to: temporary, format: .RGBX8, colorSpace: space) }
        case .tiff: try export.writeTIFFRepresentation(of: image, to: temporary, format: .RGBX16, colorSpace: space)
        }
        try Task.checkCancellation()
        _ = try FileManager.default.replaceItemAt(url, withItemAt: temporary)
    }
}

/// What Share sends: a JPEG of the edits, written only once a destination is picked. Location is left out, as `ExportSettings()` does.
/// See docs/phases/phase-36.md.
struct SharedPhoto: Transferable, Sendable {
    /// Read when a destination is picked, so the toolbar isn't rebuilt on every slider step.
    let editor: Editor
    let photo: Photo
    let name: String

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .jpeg) { SentTransferredFile(try await $0.file()) }
            .suggestedFileName { $0.name + ".jpg" }
    }

    static let folderPrefix = "Shared "

    /// In a new folder in the temporary directory, so two shares never share a name. Counts as an export, so exports
    /// run one at a time and quitting waits for it.
    func file() async throws -> URL {
        Self.removeOld()
        let folder = FileManager.default.temporaryDirectory.appending(path: Self.folderPrefix + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: name + ".jpg"), photo = photo
        let (state, earlier, id) = await MainActor.run { (editor.state, Array(Editor.exports.values), UUID()) }
        let task = Task.detached(priority: .userInitiated) {
            // One at a time, because each needs a lot of memory.
            for export in earlier { _ = await export.result }
            await Editor.findWhatIsNeeded(state, in: photo)
            try Renderer.shared.write(photo, state, ExportSettings(), to: url)
        }
        await MainActor.run { Editor.exports[id] = task }
        let result = await task.result
        await MainActor.run {
            Editor.exports[id] = nil
            if !editor.showsExport { photo.releasePrepared() }
            editor.canvas?.needsDisplay = true // drawing frees the full-size images the share needed
        }
        try result.get()
        return url
    }

    /// Shares from more than a day ago. The receiving app has long since copied them.
    private static func removeOld() {
        let temporary = FileManager.default.temporaryDirectory, dayAgo = Date.now.addingTimeInterval(-86_400)
        let old = (try? FileManager.default.contentsOfDirectory(at: temporary, includingPropertiesForKeys: [.creationDateKey])) ?? []
        for folder in old where folder.lastPathComponent.hasPrefix(folderPrefix) {
            if let made = try? folder.resourceValues(forKeys: [.creationDateKey]).creationDate, made < dayAgo { try? FileManager.default.removeItem(at: folder) }
        }
    }
}
