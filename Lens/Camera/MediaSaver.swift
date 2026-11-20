import AVFoundation
import ImageIO
import Photos

nonisolated enum MediaKind: Sendable { case photo, video, audio }

nonisolated struct SaveTarget: Sendable {
    var destination: SaveDestination
    var photoFolder: URL
    var videoFolder: URL
}

/// Moves finished captures from the temp folder to their destination. Runs off the main thread.
nonisolated enum MediaSaver {
    static func tempURL(ext: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("Lens-\(UUID().uuidString).\(ext)")
    }

    /// Returns the final file URL, or nil when the file went into the Photos library.
    static func store(_ file: URL, kind: MediaKind, target: SaveTarget) async throws -> URL? {
        if target.destination == .photos, kind != .audio {
            try await addToPhotos(file, kind: kind)
            return nil
        }
        let folder = kind == .photo ? target.photoFolder : target.videoFolder
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let destination = uniqueURL(in: folder, ext: file.pathExtension)
        try FileManager.default.moveItem(at: file, to: destination)
        Log.storage.info("Saved \(destination.lastPathComponent, privacy: .private) to folder")
        return destination
    }

    private static func addToPhotos(_ file: URL, kind: MediaKind) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { throw LensError.photosDenied }
        try await PHPhotoLibrary.shared().performChanges {
            let options = PHAssetResourceCreationOptions()
            options.shouldMoveFile = true
            PHAssetCreationRequest.forAsset()
                .addResource(with: kind == .photo ? .photo : .video, fileURL: file, options: options)
        }
        Log.storage.info("Saved \(kind == .photo ? "photo" : "video", privacy: .public) to Photos library")
    }

    /// MOV → MP4 without re-encoding: only the container changes, so it costs I/O and no encoder time.
    static func remuxToMP4(_ source: URL) async throws -> URL {
        guard let export = AVAssetExportSession(asset: AVURLAsset(url: source),
                                                presetName: AVAssetExportPresetPassthrough) else {
            throw LensError.exportFailed
        }
        let output = source.deletingPathExtension().appendingPathExtension("mp4")
        try await export.export(to: output, as: .mp4)
        try? FileManager.default.removeItem(at: source)
        return output
    }

    /// Lossless trim: passthrough export of a time range into "<name> (Trimmed).<ext>" next to the source.
    static func trim(_ source: URL, from start: CMTime, to end: CMTime) async throws -> URL {
        let ext = source.pathExtension.lowercased()
        let fileType: AVFileType = switch ext {
        case "mp4": .mp4
        case "m4a": .m4a
        case "wav": .wav
        default: .mov
        }
        guard let export = AVAssetExportSession(asset: AVURLAsset(url: source), presetName: AVAssetExportPresetPassthrough) else {
            throw LensError.exportFailed
        }
        export.timeRange = CMTimeRange(start: start, end: end)
        let base = source.deletingPathExtension().lastPathComponent + " (Trimmed)"
        var output = source.deletingLastPathComponent().appendingPathComponent(base).appendingPathExtension(ext)
        var n = 2
        while FileManager.default.fileExists(atPath: output.path) {
            output = source.deletingLastPathComponent().appendingPathComponent("\(base) \(n)").appendingPathExtension(ext)
            n += 1
        }
        try await export.export(to: output, as: fileType)
        return output
    }

    static func uniqueURL(in folder: URL, ext: String) -> URL {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        let base = "Lens \(formatter.string(from: Date()))"
        var url = folder.appendingPathComponent(base).appendingPathExtension(ext)
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent("\(base) \(n)").appendingPathExtension(ext)
            n += 1
        }
        return url
    }
}

/// Small thumbnails without decoding full-resolution images into memory.
nonisolated enum Thumbnailer {
    static let maxPixel = 160

    static func image(at url: URL, maxPixel: Int = Thumbnailer.maxPixel) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    static func movieFrame(at url: URL) async -> CGImage? {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.maximumSize = CGSize(width: maxPixel, height: maxPixel)
        generator.appliesPreferredTrackTransform = true
        return try? await generator.image(at: .zero).image
    }
}
